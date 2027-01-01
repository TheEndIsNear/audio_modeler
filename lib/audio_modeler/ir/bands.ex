defmodule AudioModeler.IR.Bands do
  @moduledoc """
  Octave-band decomposition of an impulse response.

  All bands are isolated together with an FFT-domain bandpass (zeroing the bins
  outside each band's edges), then each band's reverberation time and relative
  energy level are computed. This reveals *which frequencies* the room sustains,
  which is the basis for the EQ recommendations.

  The work is fully batched across bands — one inverse FFT, one decay-curve
  scan, and one regression over a `{bands, samples}` tensor — so it stays on the
  native backend and runs in a single pass rather than looping per band.

  Bands are limited to those fully below the Nyquist frequency so results stay
  trustworthy.
  """

  import Nx.Defn

  defmodule Band do
    @moduledoc "A computed octave-band result."

    @enforce_keys [:center, :rt60, :reliable?, :r2, :energy_db]
    defstruct [:center, :rt60, :reliable?, :r2, :energy_db]

    @type t :: %__MODULE__{
            center: float(),
            rt60: float() | nil,
            reliable?: boolean(),
            r2: float(),
            energy_db: float()
          }
  end

  @centers [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000]
  @root2 :math.sqrt(2)

  @doc "Standard octave-band centre frequencies (Hz)."
  @spec centers() :: [pos_integer()]
  def centers, do: @centers

  @doc """
  Analyzes an IR per octave band.

  Returns a list of maps ordered low→high, each with:

    * `:center` – band centre frequency (Hz)
    * `:rt60` – reverberation time (s) from the T20 slope, or `nil`
    * `:reliable?` – whether the decay fit met the confidence threshold
    * `:energy_db` – band energy relative to the loudest band (dB, ≤ 0)
  """
  @spec analyze(Nx.Tensor.t(), pos_integer()) :: [Band.t()]
  def analyze(h, sample_rate) do
    nyquist = sample_rate / 2.0
    usable = Enum.filter(@centers, fn c -> c * @root2 < nyquist end)

    n = Nx.size(h)
    padded_len = next_pow2(n)

    lows = Enum.map(usable, &(&1 / @root2))
    highs = Enum.map(usable, &(&1 * @root2))

    %{rt60: rt60, r2: r2, min_db: min_db, energy_db: energy_db} =
      band_stats(
        pad_to(h, padded_len),
        Nx.tensor(lows, type: :f32),
        Nx.tensor(highs, type: :f32),
        n: n,
        sample_rate: sample_rate
      )

    rt60 = Nx.to_flat_list(rt60)
    r2 = Nx.to_flat_list(r2)
    min_db = Nx.to_flat_list(min_db)
    energy_db = Nx.to_flat_list(energy_db)

    [usable, rt60, r2, min_db, energy_db]
    |> Enum.zip()
    |> Enum.map(fn {center, rt, r_squared, min, e_db} ->
      reliable? = r_squared >= 0.95 and min <= -30.0
      seconds = if rt > 0.0 and rt < 60.0, do: rt, else: nil

      %Band{
        center: center,
        rt60: seconds,
        reliable?: reliable?,
        r2: r_squared,
        energy_db: e_db
      }
    end)
  end

  @doc "Analyzes octave bands directly from a loaded IR (mono mix)."
  @spec analyze(AudioModeler.IR.Loader.t()) :: [Band.t()]
  def analyze(%AudioModeler.IR.Loader{} = ir) do
    analyze(AudioModeler.IR.Loader.mono(ir), ir.sample_rate)
  end

  # Batched octave-band analysis. Builds a {bands, padded} bank of bandpassed
  # signals in one inverse FFT, integrates all decay curves in one scan, and
  # fits the T20 slope for every band at once. Returns per-band {bands}-shaped
  # tensors for RT60 (seconds), fit R², decay floor, and relative energy (dB).
  defnp band_stats(padded, lows, highs, opts \\ []) do
    n = opts[:n]
    sample_rate = opts[:sample_rate]
    padded_len = Nx.size(padded)
    spectrum = Nx.fft(padded)

    k = Nx.iota({padded_len})
    half = div(padded_len, 2)
    folded = Nx.select(k > half, k - padded_len, k)
    freqs = Nx.abs(folded) * (sample_rate / padded_len)

    # {bands, padded} band masks from per-band edge frequencies.
    freqs_r = Nx.reshape(freqs, {1, padded_len})
    lows_c = Nx.reshape(lows, {:auto, 1})
    highs_c = Nx.reshape(highs, {:auto, 1})
    mask = freqs_r >= lows_c and freqs_r <= highs_c

    spectrum_b = Nx.broadcast(Nx.reshape(spectrum, {1, padded_len}), Nx.shape(mask))
    filtered = Nx.select(mask, spectrum_b, Nx.complex(0.0, 0.0))

    # One batched inverse FFT over the last axis -> time-domain band signals.
    bands_time = Nx.real(Nx.ifft(filtered))
    bands_time = Nx.slice_along_axis(bands_time, 0, n, axis: 1)

    energy = bands_time ** 2
    total = Nx.sum(energy, axes: [1])

    # Schroeder backward integration per band (reverse cumsum along time).
    reversed = Nx.reverse(energy, axes: [1])
    edc = Nx.reverse(Nx.cumulative_sum(reversed, axis: 1), axes: [1])
    edc_norm = edc / Nx.reshape(total + 1.0e-20, {:auto, 1})
    edc_db = 10.0 * Nx.log10(Nx.max(edc_norm, 1.0e-12))

    {rt60, r2, min_db} = fit_t20(edc_db, sample_rate)

    max_total = Nx.reduce_max(total)
    energy_db = 10.0 * Nx.log10(Nx.max(total, 1.0e-20) / Nx.max(max_total, 1.0e-20))

    %{rt60: rt60, r2: r2, min_db: min_db, energy_db: energy_db}
  end

  # Batched T20 fit (-5 to -25 dB) across all bands of a {bands, samples} EDC.
  defnp fit_t20(edc_db, sample_rate) do
    {bands, n} = Nx.shape(edc_db)
    x = Nx.broadcast(Nx.reshape(Nx.iota({n}, type: :f32), {1, n}), {bands, n})

    mask = Nx.as_type(edc_db <= -5.0 and edc_db >= -25.0, :f32)

    count = Nx.sum(mask, axes: [1])
    safe = Nx.max(count, 1.0)

    sum_x = Nx.sum(mask * x, axes: [1])
    sum_y = Nx.sum(mask * edc_db, axes: [1])
    sum_xy = Nx.sum(mask * x * edc_db, axes: [1])
    sum_xx = Nx.sum(mask * x * x, axes: [1])

    denom = count * sum_xx - sum_x ** 2
    denom = Nx.select(denom == 0.0, 1.0e-12, denom)
    slope = (count * sum_xy - sum_x * sum_y) / denom
    intercept = (sum_y - slope * sum_x) / safe

    mean_y = Nx.reshape(sum_y / safe, {:auto, 1})

    pred =
      slope
      |> Nx.reshape({:auto, 1})
      |> Nx.multiply(x)
      |> Nx.add(Nx.reshape(intercept, {:auto, 1}))

    ss_res = Nx.sum(mask * (edc_db - pred) ** 2, axes: [1])
    ss_tot = Nx.sum(mask * (edc_db - mean_y) ** 2, axes: [1])
    ss_tot = Nx.select(ss_tot == 0.0, 1.0e-12, ss_tot)
    r2 = 1.0 - ss_res / ss_tot

    # slope is dB/sample (negative). Time for a 60 dB decay, in seconds.
    neg = Nx.select(slope < 0.0, slope, -1.0e30)
    rt60 = -60.0 / neg / sample_rate

    min_db = Nx.reduce_min(edc_db, axes: [1])
    {rt60, r2, min_db}
  end

  defp pad_to(t, target) do
    cur = Nx.size(t)
    Nx.pad(t, 0.0, [{0, target - cur, 0}])
  end

  defp next_pow2(n) do
    :math.pow(2, Float.ceil(:math.log2(n))) |> round()
  end
end
