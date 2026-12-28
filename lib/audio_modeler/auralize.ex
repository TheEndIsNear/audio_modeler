defmodule AudioModeler.Auralize do
  @moduledoc """
  Renders auralized audio: a dry source played "in" a room by convolving it with
  the room's impulse response, optionally with the suggested EQ applied first.

  Everything runs on the native Nx backend:

    * convolution is done by FFT (multiply spectra, inverse transform), and
    * the EQ is applied in the frequency domain using the same composite bell
      curve shown on the Frequency page, so the audible EQ matches the visual.

  Three variants are produced and cached together per `{file, source}`:

    * `:dry` – the source alone
    * `:wet` – source ⊛ IR (the room)
    * `:eq`  – (EQ · source) ⊛ IR (the room with corrective EQ)

  The `:wet` and `:eq` variants share a normalization factor so the EQ's level
  change is audible and fair in an A/B comparison.
  """

  alias AudioModeler.Auralize.Synth
  alias AudioModeler.IR
  alias AudioModeler.IR.Bands
  alias AudioModeler.IR.EQ
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.WavEncoder

  @cache :auralize_cache
  @variants [:dry, :wet, :eq]

  @doc "Ensures the ETS cache table exists (called from the supervision tree)."
  def init_cache do
    if :ets.whereis(@cache) == :undefined do
      :ets.new(@cache, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  @doc "List of renderable variant ids."
  def variants, do: @variants

  @doc """
  Returns the WAV binary for a `{file, source, variant}`, rendering and caching
  all variants on a cache miss.
  """
  @spec wav(String.t(), String.t(), atom()) :: {:ok, binary()} | {:error, term()}
  def wav(file, source, variant) when variant in @variants do
    with :ok <- validate(file, source),
         {:ok, rendered} <- fetch(file, source) do
      {:ok, Map.fetch!(rendered, variant)}
    end
  end

  def wav(_file, _source, _variant), do: {:error, :unknown_variant}

  defp validate(file, source) do
    cond do
      not Enum.any?(IR.list(), &(&1.name == file)) -> {:error, :unknown_file}
      not Synth.valid?(source) -> {:error, :unknown_source}
      true -> :ok
    end
  end

  defp fetch(file, source) do
    init_cache()

    case :ets.lookup(@cache, {file, source}) do
      [{_, rendered}] ->
        {:ok, rendered}

      [] ->
        with {:ok, rendered} <- render(file, source) do
          :ets.insert(@cache, {{file, source}, rendered})
          {:ok, rendered}
        end
    end
  end

  defp render(file, source) do
    path = Path.join(IR.dir(), file)

    with {:ok, ir} <- Loader.load(path) do
      sr = ir.sample_rate
      h = Loader.mono(ir)
      dry = Synth.signal(source, sr)

      eq_bands = file |> eq_for(h, sr)

      %{dry: dry_sig, wet: wet_sig, eq: eq_sig} = process(dry, h, eq_bands, sr)

      {:ok,
       %{
         dry: WavEncoder.encode(dry_sig, sr),
         wet: WavEncoder.encode(wet_sig, sr),
         eq: WavEncoder.encode(eq_sig, sr)
       }}
    end
  end

  defp eq_for(_file, h, sr) do
    h
    |> Bands.analyze(sr)
    |> EQ.suggest()
    |> Map.fetch!(:bands)
  end

  # FFT convolution of dry ⊛ ir, plus an EQ'd variant. Returns normalized
  # dry/wet/eq signal tensors.
  defp process(dry, ir, eq_bands, sr) do
    nd = Nx.size(dry)
    ni = Nx.size(ir)
    out_len = nd + ni - 1
    pad = next_pow2(out_len)

    dry_f = Nx.fft(pad_to(dry, pad))
    ir_f = Nx.fft(pad_to(ir, pad))

    wet_f = Nx.multiply(dry_f, ir_f)
    wet = trim(Nx.real(Nx.ifft(wet_f)), out_len)

    gain = eq_gain(pad, sr, eq_bands)
    eq_dry_f = Nx.multiply(dry_f, gain)
    eq_wet_f = Nx.multiply(eq_dry_f, ir_f)
    eq_wet = trim(Nx.real(Nx.ifft(eq_wet_f)), out_len)

    # Shared normalization for wet/eq so level differences stay audible.
    wet_peak = wet |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)
    scale = 0.9 / wet_peak

    %{
      dry: normalize_alone(dry),
      wet: Nx.multiply(wet, scale),
      eq: Nx.multiply(eq_wet, scale)
    }
  end

  # Linear EQ magnitude per FFT bin from the composite bell curve (Gaussian
  # bells in octaves, matching the Frequency page's displayed curve).
  defp eq_gain(n, sample_rate, eq_bands) do
    freqs = bin_freqs(n, sample_rate) |> Nx.add(1.0e-6)
    ln2 = :math.log(2)

    db =
      Enum.reduce(eq_bands, Nx.broadcast(Nx.tensor(0.0, type: :f32), {n}), fn band, acc ->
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
end
