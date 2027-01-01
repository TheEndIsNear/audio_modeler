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

  alias AudioModeler.Auralize.Source
  alias AudioModeler.Biquad
  alias AudioModeler.IR
  alias AudioModeler.IR.Bands
  alias AudioModeler.IR.EQ
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.WavEncoder
  alias AudioModeler.Store

  defmodule IRCore do
    @moduledoc "Persistent FFT core data needed to reconstruct an auralized base."

    @enforce_keys [:sr, :pad, :out_len, :ir_f]
    defstruct [:sr, :pad, :out_len, :ir_f]

    @type t :: %__MODULE__{
            sr: pos_integer(),
            pad: pos_integer(),
            out_len: pos_integer(),
            ir_f: binary()
          }
  end

  defmodule Base do
    @moduledoc "In-memory tensors shared across dry, wet, and EQ rendering."

    @enforce_keys [:sr, :pad, :out_len, :dry, :dry_f, :ir_f, :wet, :scale]
    defstruct [:sr, :pad, :out_len, :dry, :dry_f, :ir_f, :wet, :scale]

    @type t :: %__MODULE__{
            sr: pos_integer(),
            pad: pos_integer(),
            out_len: pos_integer(),
            dry: Nx.Tensor.t(),
            dry_f: Nx.Tensor.t(),
            ir_f: Nx.Tensor.t(),
            wet: Nx.Tensor.t(),
            scale: float()
          }
  end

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
    AudioModeler.Telemetry.span(
      [:audio_modeler, :auralize, :render],
      %{file: file, source: source, variant: variant},
      fn ->
        with :ok <- validate(file, source) do
          wav =
            persistent_wav({:wav_v1, fp(file), source, variant}, fn ->
              {:ok, base} = base(file, source)
              encode_base(base, variant)
            end)

          {:ok, wav}
        end
      end
    )
  end

  @doc """
  WAV binary for the in-room + EQ variant.

  `eq` is one of:

    * `:suggested` – use the suggested correction (peaking bands, no HPF/LPF),
    * a list of `AudioModeler.Filter.Band` structs, or
    * a `AudioModeler.Filter.Spec` struct.

  Bands carrying `on: false` are bypassed. An empty/no-op spec renders
  identically to the plain in-room variant.
  """
  @spec eq_wav(
          String.t(),
          String.t(),
          :suggested | [AudioModeler.Filter.Band.t()] | AudioModeler.Filter.Spec.t()
        ) ::
          {:ok, binary()} | {:error, term()}
  def eq_wav(file, source, :suggested) do
    AudioModeler.Telemetry.span(
      [:audio_modeler, :auralize, :render],
      %{file: file, source: source, variant: :eq_suggested},
      fn ->
        with :ok <- validate(file, source) do
          eq_wav(file, source, %AudioModeler.Filter.Spec{bands: suggested_bands(file)})
        end
      end
    )
  end

  def eq_wav(file, source, bands) when is_list(bands) do
    eq_wav(file, source, %AudioModeler.Filter.Spec{bands: bands})
  end

  def eq_wav(file, source, %AudioModeler.Filter.Spec{} = spec) do
    AudioModeler.Telemetry.span(
      [:audio_modeler, :auralize, :render],
      %{file: file, source: source, variant: :eq},
      fn ->
        with :ok <- validate(file, source) do
          spec = normalize_spec(spec)
          key = encode_spec(spec)

          wav =
            persistent_wav({:eq_wav_v1, fp(file), source, key}, fn ->
              {:ok, base} = base(file, source)
              render_eq(base, spec)
            end)

          {:ok, wav}
        end
      end
    )
  end

  @doc "Whether the dry/wet variants of `{file, source}` are already cached."
  @spec cached?(String.t(), String.t()) :: boolean()
  def cached?(file, source) do
    init_cache()
    :ets.member(@cache, {:wav_v1, fp(file), source, :wet})
  end

  @doc """
  Mono WAV of the raw impulse response `file`.

  This is the exact signal the analysis uses (the W channel for B-format,
  otherwise a channel average), so it can be auditioned on the overview page and
  loaded into the browser's `ConvolverNode` for live auralization.
  """
  @spec ir_wav(String.t()) :: {:ok, binary()} | {:error, term()}
  def ir_wav(file) do
    if Enum.any?(IR.list(), &(&1.name == file)) do
      init_cache()

      wav =
        persistent_wav({:ir_wav_v1, fp(file)}, fn ->
          {:ok, loaded} = Loader.load(Path.join(IR.dir(), file))
          WavEncoder.encode(Loader.mono(loaded), loaded.sample_rate)
        end)

      {:ok, wav}
    else
      {:error, :unknown_file}
    end
  end

  @doc """
  Renders and caches the dry, in-room, and suggested-EQ variants up front so
  later playback is instant. Safe to run from a background task.
  """
  @spec prepare(String.t(), String.t()) :: :ok | {:error, term()}
  def prepare(file, source) do
    AudioModeler.Telemetry.span(
      [:audio_modeler, :auralize, :prepare],
      %{file: file, source: source},
      fn ->
        with :ok <- validate(file, source),
             {:ok, _} <- base_wav(file, source, :dry),
             {:ok, _} <- base_wav(file, source, :wet),
             {:ok, _} <- eq_wav(file, source, :suggested) do
          :ok
        end
      end
    )
  end

  @doc """
  Returns the suggested EQ bands for `file` as `AudioModeler.Filter.Band` structs.

  Results are cached by the IR file fingerprint.

  ## Example

      iex> is_list(AudioModeler.Auralize.suggested_bands("missing.wav"))
      true

  """
  @spec suggested_bands(String.t()) :: [AudioModeler.Filter.Band.t()]
  def suggested_bands(file) do
    path = Path.join(IR.dir(), file)

    Store.fetch({:suggested_bands_v1, file, Store.fingerprint(path)}, fn ->
      case Loader.load(path) do
        {:ok, ir} ->
          h = Loader.mono(ir)
          bands = Bands.analyze(h, ir.sample_rate)
          spectrum = AudioModeler.IR.SpectrumMetrics.analyze(h, ir.sample_rate)
          EQ.suggest(bands, spectrum.resonance_peaks).bands

        {:error, _} ->
          []
      end
    end)
  end

  @doc """
  Encodes `AudioModeler.Filter.Band` structs into a compact
  `center:gain:q:on,...` string (`on` is `1`/`0`) for URLs and cache keys.

  ## Examples

      iex> band = %AudioModeler.Filter.Band{center: 250, gain_db: -3.0, q: 1.0, on: true}
      iex> AudioModeler.Auralize.encode_eq([band])
      "250:-3:1:1"

  """
  @spec encode_eq([AudioModeler.Filter.Band.t()]) :: String.t()
  def encode_eq(bands) do
    bands
    |> Enum.sort_by(& &1.center)
    |> Enum.map_join(",", fn b ->
      on = if b.on, do: "1", else: "0"
      "#{b.center}:#{trim_float(b.gain_db)}:#{trim_float(b.q)}:#{on}"
    end)
  end

  @doc """
  Parses a `center:gain:q[:on],...` string into validated
  `AudioModeler.Filter.Band` structs. The `on` flag is optional and defaults to enabled.

  ## Examples

      iex> [band] = AudioModeler.Auralize.parse_eq("250:-99:50")
      iex> {band.center, band.gain_db, band.q, band.on}
      {250, -12.0, 8.0, true}

  """
  @spec parse_eq(String.t() | nil) :: [AudioModeler.Filter.Band.t()]
  def parse_eq(nil), do: []
  def parse_eq(""), do: []

  def parse_eq(string) do
    string
    |> String.split(",", trim: true)
    |> Enum.flat_map(&parse_band/1)
  end

  defp parse_band(part) do
    case String.split(part, ":") do
      [c, g, q | rest] ->
        with {center, _} <- Integer.parse(c),
             {gain, _} <- Float.parse(g),
             {q_val, _} <- Float.parse(q) do
          on = rest != ["0"]

          [
            %AudioModeler.Filter.Band{
              center: center,
              gain_db: clamp(gain, -12.0, 12.0),
              q: clamp(q_val, 0.3, 8.0),
              on: on
            }
          ]
        else
          _ -> []
        end

      _ ->
        []
    end
  end

  @doc """
  Encodes a `AudioModeler.Filter.Spec` (bands + HPF + LPF) into a cache-key string.

  ## Examples

      iex> spec = %AudioModeler.Filter.Spec{hpf: 80.0, lpf: 16_000.0}
      iex> AudioModeler.Auralize.encode_spec(spec)
      "|h80|l16000"

  """

  @spec encode_spec(AudioModeler.Filter.Spec.t()) :: String.t()
  def encode_spec(spec) do
    spec = normalize_spec(spec)
    "#{encode_eq(spec.bands)}|h#{trim_float(spec.hpf)}|l#{trim_float(spec.lpf)}"
  end

  defp normalize_spec(%AudioModeler.Filter.Spec{} = spec) do
    %AudioModeler.Filter.Spec{
      bands: spec.bands,
      hpf: clamp_freq(spec.hpf, 20.0, 2000.0),
      lpf: clamp_freq(spec.lpf, 500.0, 20_000.0)
    }
  end

  defp clamp_freq(nil, _lo, _hi), do: nil
  defp clamp_freq(f, lo, hi) when is_number(f), do: clamp(f * 1.0, lo, hi)

  # ---- internals ----------------------------------------------------------

  defp validate(file, source) do
    cond do
      not Enum.any?(IR.list(), &(&1.name == file)) -> {:error, :unknown_file}
      not Source.valid?(source) -> {:error, :unknown_source}
      true -> :ok
    end
  end

  # Per-{file, source} base: live tensors + shared normalization, cached in ETS.
  #
  # Only the genuinely expensive artifact — the padded IR spectrum (`ir_f`) — is
  # persisted, via the serialized `ir_core`. Everything else (the dry source, its
  # spectrum, the wet convolution, and the normalization) reconstructs cheaply
  # from it, so a restart skips re-reading and re-transforming the IR without
  # bloating the store with the full tensor set.
  defp base(file, source) do
    init_cache()
    key = {:base, fp(file), source}

    case :ets.lookup(@cache, key) do
      [{_, base}] ->
        {:ok, base}

      [] ->
        with {:ok, core} <- ir_core(file, source) do
          base = assemble_base(source, core)
          :ets.insert(@cache, {key, base})
          {:ok, base}
        end
    end
  end

  # The persisted core: the padded IR spectrum plus the metadata needed to
  # reconstruct a base. Computing it reads and FFTs the IR (the slow part);
  # afterwards it is served from the Store across restarts.
  defp ir_core(file, source) do
    Store.fetch_ok({:ir_core_v1, fp(file), source}, fn ->
      with {:ok, ir} <- Loader.load(Path.join(IR.dir(), file)) do
        sr = ir.sample_rate
        h = Loader.mono(ir)
        dry = cached_dry(source, sr)

        out_len = Nx.size(dry) + Nx.size(h) - 1
        pad = next_pow2(out_len)
        ir_f = cached_ir_fft(file, h, pad)

        {:ok,
         %IRCore{
           sr: sr,
           pad: pad,
           out_len: out_len,
           ir_f: IO.iodata_to_binary(Nx.serialize(ir_f))
         }}
      end
    end)
  end

  defp assemble_base(source, %IRCore{sr: sr, pad: pad, out_len: out_len, ir_f: ir_f_bin}) do
    ir_f = Nx.backend_copy(Nx.deserialize(ir_f_bin))
    dry = cached_dry(source, sr)
    dry_f = cached_dry_fft(source, dry, sr, pad)

    wet_f = Nx.multiply(dry_f, ir_f)
    wet = trim(Nx.real(Nx.ifft(wet_f)), out_len)
    wet_peak = wet |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)

    %Base{
      sr: sr,
      pad: pad,
      out_len: out_len,
      dry: dry,
      dry_f: dry_f,
      ir_f: ir_f,
      wet: wet,
      scale: 0.9 / wet_peak
    }
  end

  defp encode_base(base, :dry), do: WavEncoder.encode(normalize_alone(base.dry), base.sr)
  defp encode_base(base, :wet), do: WavEncoder.encode(Nx.multiply(base.wet, base.scale), base.sr)

  defp render_eq(base, spec) do
    case Biquad.spec_coefficients(spec, base.sr) do
      [] ->
        encode_base(base, :wet)

      coeffs ->
        gain = biquad_response(base.pad, coeffs)
        eq_wet_f = base.dry_f |> Nx.multiply(base.ir_f) |> Nx.multiply(gain)
        eq_wet = trim(Nx.real(Nx.ifft(eq_wet_f)), base.out_len)
        WavEncoder.encode(Nx.multiply(eq_wet, base.scale), base.sr)
    end
  end

  defp cached_dry(source, sr) do
    cache_fetch({:dry, source, sr}, fn -> Source.signal(source, sr) end)
  end

  defp cached_ir_fft(file, h, pad) do
    cache_fetch({:ir_fft, fp(file), pad}, fn -> Nx.fft(pad_to(h, pad)) end)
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

  # Two-tier fetch for WAV binaries: the hot in-memory ETS cache backed by the
  # on-disk Store, sharing one fingerprint-aware key so replacing a file's bytes
  # invalidates both layers together. A disk hit is promoted to ETS and avoids
  # ever building the room base, so previously-rendered variants play instantly
  # after a restart.
  defp persistent_wav(key, fun) do
    init_cache()

    case :ets.lookup(@cache, key) do
      [{_, value}] ->
        value

      [] ->
        value = Store.fetch(key, fun)
        :ets.insert(@cache, {key, value})
        value
    end
  end

  defp fp(file), do: Store.fingerprint(Path.join(IR.dir(), file))

  # Exact complex frequency response of a cascade of biquads (given as coefficient
  # tuples), evaluated at every FFT bin. Multiplying the spectrum by this is
  # equivalent to running the minimum-phase IIR biquads in the time domain (with
  # negligible wrap-around given the heavy zero-padding), so it matches a DAW's
  # channel-strip EQ in both magnitude and phase.
  defp biquad_response(n, coeffs) do
    k = Nx.iota({n}, type: :f32)
    half = div(n, 2)
    # Signed bin index -> normalized angular frequency w = 2*pi*k/n. The negative
    # frequencies (k > n/2) make the response conjugate-symmetric, so the output
    # stays real.
    signed = Nx.select(Nx.greater(k, half), Nx.subtract(k, n), k)
    w = Nx.multiply(signed, 2.0 * :math.pi() / n)

    cos_w = Nx.cos(w)
    sin_w = Nx.sin(w)
    cos_2w = Nx.cos(Nx.multiply(w, 2.0))
    sin_2w = Nx.sin(Nx.multiply(w, 2.0))

    ones = Nx.complex(Nx.broadcast(1.0, {n}), Nx.broadcast(0.0, {n}))

    Enum.reduce(coeffs, ones, fn {b0, b1, b2, a0, a1, a2}, acc ->
      num_re = cos_w |> Nx.multiply(b1) |> Nx.add(Nx.multiply(cos_2w, b2)) |> Nx.add(b0)
      num_im = sin_w |> Nx.multiply(b1) |> Nx.add(Nx.multiply(sin_2w, b2)) |> Nx.negate()
      den_re = cos_w |> Nx.multiply(a1) |> Nx.add(Nx.multiply(cos_2w, a2)) |> Nx.add(a0)
      den_im = sin_w |> Nx.multiply(a1) |> Nx.add(Nx.multiply(sin_2w, a2)) |> Nx.negate()

      h = Nx.divide(Nx.complex(num_re, num_im), Nx.complex(den_re, den_im))
      Nx.multiply(acc, h)
    end)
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

  defp trim_float(nil), do: "nil"

  defp trim_float(v) do
    v
    |> :erlang.float_to_binary(decimals: 2)
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
  end
end
