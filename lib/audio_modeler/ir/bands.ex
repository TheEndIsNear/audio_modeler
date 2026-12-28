defmodule AudioModeler.IR.Bands do
  @moduledoc """
  Octave-band decomposition of an impulse response.

  Each band is isolated with an FFT-domain bandpass (zeroing the bins outside
  the band edges), then its reverberation time and relative energy level are
  computed. This reveals *which frequencies* the room sustains, which is the
  basis for the EQ recommendations.

  Bands are limited to those fully below the Nyquist frequency so results stay
  trustworthy.
  """

  alias AudioModeler.IR.Decay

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
  @spec analyze(Nx.Tensor.t(), pos_integer()) :: [map()]
  def analyze(h, sample_rate) do
    nyquist = sample_rate / 2.0

    usable =
      Enum.filter(@centers, fn c -> c * @root2 < nyquist end)

    n = Nx.size(h)
    padded_len = next_pow2(n)
    padded = pad_to(h, padded_len)
    spectrum = Nx.fft(padded)

    raw =
      Enum.map(usable, fn center ->
        low = center / @root2
        high = center * @root2
        band = bandpass(spectrum, padded_len, sample_rate, low, high)
        band = band[0..(n - 1)//1]

        energy = band |> Nx.pow(2) |> Nx.sum() |> Nx.to_number()
        fit = Decay.fit(Decay.edc_db(band), sample_rate, -5.0, -25.0)

        %{
          center: center,
          rt60: fit.seconds,
          reliable?: fit.reliable?,
          r2: fit.r2,
          energy: energy
        }
      end)

    max_energy = raw |> Enum.map(& &1.energy) |> Enum.max(fn -> 1.0e-20 end) |> max(1.0e-20)

    Enum.map(raw, fn band ->
      band
      |> Map.put(:energy_db, 10.0 * :math.log10(max(band.energy, 1.0e-20) / max_energy))
      |> Map.delete(:energy)
    end)
  end

  @doc "Analyzes octave bands directly from a loaded IR (mono mix)."
  @spec analyze(AudioModeler.IR.Loader.t()) :: [map()]
  def analyze(%AudioModeler.IR.Loader{} = ir) do
    analyze(AudioModeler.IR.Loader.mono(ir), ir.sample_rate)
  end

  # Zero all FFT bins outside [low, high] (symmetric for +/- frequencies) and
  # return the real part of the inverse transform.
  defp bandpass(spectrum, n, sample_rate, low, high) do
    freqs = bin_freqs(n, sample_rate)
    mask = Nx.logical_and(Nx.greater_equal(freqs, low), Nx.less_equal(freqs, high))
    filtered = Nx.select(mask, spectrum, Nx.complex(0.0, 0.0))
    Nx.real(Nx.ifft(filtered))
  end

  # Absolute frequency magnitude for each FFT bin, folding negative frequencies.
  defp bin_freqs(n, sample_rate) do
    k = Nx.iota({n})
    half = div(n, 2)
    folded = Nx.select(Nx.greater(k, half), Nx.subtract(k, n), k)
    folded |> Nx.abs() |> Nx.multiply(sample_rate / n)
  end

  defp pad_to(t, target) do
    cur = Nx.size(t)
    Nx.pad(t, 0.0, [{0, target - cur, 0}])
  end

  defp next_pow2(n) do
    :math.pow(2, Float.ceil(:math.log2(n))) |> round()
  end
end
