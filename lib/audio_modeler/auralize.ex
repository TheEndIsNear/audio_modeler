defmodule AudioModeler.Auralize do
  @moduledoc """
  Renders auralized audio: a dry source played "in" a room by convolving it with
  the room's impulse response, optionally with an EQ applied first.

  Everything runs on the native Nx backend:

    * convolution is done by FFT (multiply spectra, inverse transform), and
    * the EQ is applied in the frequency domain using the same composite bell
      curve shown on the Frequency page, so the audible EQ matches the visual.

  The EQ can be the suggested correction or a user-customized band list.

  ## Caching

  Expensive intermediates are cached in ETS and shared across renders:

    * the padded IR spectrum per `{file, pad}` (the dominant cost, shared by both
      dry sources of a room),
    * the synthesized dry source and its spectrum,
    * a per-`{file, source}` "base" (dry/wet signals + shared normalization), and
    * the encoded WAV for each variant, keyed by EQ settings for the EQ variant.

  `:wet` and `:eq` share one normalization factor so the EQ's level change is
  audible and fair in an A/B comparison.
  """

  alias AudioModeler.Auralize.Synth
  alias AudioModeler.IR
  alias AudioModeler.IR.Bands
  alias AudioModeler.IR.EQ
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.WavEncoder

  @cache :auralize_cache

  @doc "Ensures the ETS cache table exists (called from the supervision tree)."
  def init_cache do
    if :ets.whereis(@cache) == :undefined do
      :ets.new(@cache, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  @doc "WAV binary for the dry or in-room (wet) variant of `{file, source}`."
  @spec base_wav(String.t(), String.t(), :dry | :wet) ::
          {:ok, binary()} | {:error, term()}
  def base_wav(file, source, variant) when variant in [:dry, :wet] do
    with :ok <- validate(file, source),
         {:ok, base} <- base(file, source) do
      {:ok, cache_fetch({:wav, file, source, variant}, fn -> encode_base(base, variant) end)}
    end
  end

  @doc """
  WAV binary for the in-room + EQ variant.

  `eq` is either `:suggested` or an explicit list of `%{center, gain_db, q}`
  bands. An empty list renders identically to the plain in-room variant.
  """
  @spec eq_wav(String.t(), String.t(), :suggested | [map()]) ::
          {:ok, binary()} | {:error, term()}
  def eq_wav(file, source, :suggested) do
    with :ok <- validate(file, source) do
      eq_wav(file, source, suggested_bands(file))
    end
  end

  def eq_wav(file, source, bands) when is_list(bands) do
    with :ok <- validate(file, source),
         {:ok, base} <- base(file, source) do
      key = encode_eq(bands)
      {:ok, cache_fetch({:eq_wav, file, source, key}, fn -> render_eq(base, bands) end)}
    end
  end

  @doc "Whether the dry/wet variants of `{file, source}` are already cached."
  @spec cached?(String.t(), String.t()) :: boolean()
  def cached?(file, source) do
    init_cache()
    :ets.member(@cache, {:wav, file, source, :wet})
  end

  @doc """
  Renders and caches the dry, in-room, and suggested-EQ variants up front so
  later playback is instant. Safe to run from a background task.
  """
  @spec prepare(String.t(), String.t()) :: :ok | {:error, term()}
  def prepare(file, source) do
    with :ok <- validate(file, source),
         {:ok, _} <- base_wav(file, source, :dry),
         {:ok, _} <- base_wav(file, source, :wet),
         {:ok, _} <- eq_wav(file, source, :suggested) do
      :ok
    end
  end

  @doc "The suggested EQ bands for `file` (`[%{center, gain_db, q}]`)."
  @spec suggested_bands(String.t()) :: [map()]
  def suggested_bands(file) do
    path = Path.join(IR.dir(), file)

    case Loader.load(path) do
      {:ok, ir} -> ir |> Bands.analyze() |> EQ.suggest() |> Map.fetch!(:bands)
      {:error, _} -> []
    end
  end

  @doc "Encodes EQ bands into a compact `center:gain:q,...` string for URLs/cache keys."
  @spec encode_eq([map()]) :: String.t()
  def encode_eq(bands) do
    bands
    |> Enum.sort_by(& &1.center)
    |> Enum.map_join(",", fn b -> "#{b.center}:#{trim_float(b.gain_db)}:#{trim_float(b.q)}" end)
  end

  @doc "Parses a `center:gain:q,...` string back into validated EQ bands."
  @spec parse_eq(String.t() | nil) :: [map()]
  def parse_eq(nil), do: []
  def parse_eq(""), do: []

  def parse_eq(string) do
    string
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn part ->
      case String.split(part, ":") do
        [c, g, q] ->
          with {center, _} <- Integer.parse(c),
               {gain, _} <- Float.parse(g),
               {q_val, _} <- Float.parse(q) do
            [%{center: center, gain_db: clamp(gain, -12.0, 12.0), q: clamp(q_val, 0.3, 8.0)}]
          else
            _ -> []
          end

        _ ->
          []
      end
    end)
  end

  # ---- internals ----------------------------------------------------------

  defp validate(file, source) do
    cond do
      not Enum.any?(IR.list(), &(&1.name == file)) -> {:error, :unknown_file}
      not Synth.valid?(source) -> {:error, :unknown_source}
      true -> :ok
    end
  end

  # Per-{file, source} base: cached tensors + shared normalization.
  defp base(file, source) do
    init_cache()

    case :ets.lookup(@cache, {:base, file, source}) do
      [{_, base}] ->
        {:ok, base}

      [] ->
        with {:ok, base} <- compute_base(file, source) do
          :ets.insert(@cache, {{:base, file, source}, base})
          {:ok, base}
        end
    end
  end

  defp compute_base(file, source) do
    with {:ok, ir} <- Loader.load(Path.join(IR.dir(), file)) do
      sr = ir.sample_rate
      h = Loader.mono(ir)
      dry = cached_dry(source, sr)

      out_len = Nx.size(dry) + Nx.size(h) - 1
      pad = next_pow2(out_len)

      ir_f = cached_ir_fft(file, h, pad)
      dry_f = cached_dry_fft(source, dry, sr, pad)

      wet_f = Nx.multiply(dry_f, ir_f)
      wet = trim(Nx.real(Nx.ifft(wet_f)), out_len)

      wet_peak = wet |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)

      {:ok,
       %{
         sr: sr,
         pad: pad,
         out_len: out_len,
         dry: dry,
         dry_f: dry_f,
         ir_f: ir_f,
         wet: wet,
         scale: 0.9 / wet_peak
       }}
    end
  end

  defp encode_base(base, :dry), do: WavEncoder.encode(normalize_alone(base.dry), base.sr)
  defp encode_base(base, :wet), do: WavEncoder.encode(Nx.multiply(base.wet, base.scale), base.sr)

  defp render_eq(base, []), do: encode_base(base, :wet)

  defp render_eq(base, bands) do
    gain = eq_gain(base.pad, base.sr, bands)
    eq_wet_f = base.dry_f |> Nx.multiply(base.ir_f) |> Nx.multiply(gain)
    eq_wet = trim(Nx.real(Nx.ifft(eq_wet_f)), base.out_len)
    WavEncoder.encode(Nx.multiply(eq_wet, base.scale), base.sr)
  end

  defp cached_dry(source, sr) do
    cache_fetch({:dry, source, sr}, fn -> Synth.signal(source, sr) end)
  end

  defp cached_ir_fft(file, h, pad) do
    cache_fetch({:ir_fft, file, pad}, fn -> Nx.fft(pad_to(h, pad)) end)
  end

  defp cached_dry_fft(source, dry, sr, pad) do
    cache_fetch({:dry_fft, source, sr, pad}, fn -> Nx.fft(pad_to(dry, pad)) end)
  end

  defp cache_fetch(key, fun) do
    init_cache()

    case :ets.lookup(@cache, key) do
      [{_, value}] ->
        value

      [] ->
        value = fun.()
        :ets.insert(@cache, {key, value})
        value
    end
  end

  # Linear EQ magnitude per FFT bin from the composite bell curve (Gaussian
  # bells in octaves, matching the Frequency page's displayed curve).
  defp eq_gain(n, sample_rate, bands) do
    freqs = bin_freqs(n, sample_rate) |> Nx.add(1.0e-6)
    ln2 = :math.log(2)

    db =
      Enum.reduce(bands, Nx.broadcast(Nx.tensor(0.0, type: :f32), {n}), fn band, acc ->
        ratio = Nx.divide(Nx.log(Nx.divide(freqs, band.center)), ln2)
        bw = 1.0 / band.q
        response = Nx.exp(Nx.divide(Nx.pow(ratio, 2), -2.0 * bw * bw))
        Nx.add(acc, Nx.multiply(response, band.gain_db))
      end)

    Nx.pow(10.0, Nx.divide(db, 20.0))
  end

  defp bin_freqs(n, sample_rate) do
    k = Nx.iota({n})
    half = div(n, 2)
    folded = Nx.select(Nx.greater(k, half), Nx.subtract(k, n), k)
    folded |> Nx.abs() |> Nx.multiply(sample_rate / n)
  end

  defp normalize_alone(sig) do
    peak = sig |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)
    Nx.multiply(sig, 0.9 / peak)
  end

  defp trim(t, len), do: t[0..(len - 1)//1]

  defp pad_to(t, target) do
    cur = Nx.size(t)
    Nx.pad(t, 0.0, [{0, target - cur, 0}])
  end

  defp next_pow2(n), do: :math.pow(2, Float.ceil(:math.log2(n))) |> round()

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  defp trim_float(v) do
    v
    |> Float.round(2)
    |> Float.to_string()
  end
end
