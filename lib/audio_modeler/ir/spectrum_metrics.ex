defmodule AudioModeler.IR.SpectrumMetrics do
  @moduledoc "Spectral centroid, tilt, flatness, and prominent resonance measurements."

  alias AudioModeler.IR.SpectrumSummary

  def analyze(h, sample_rate) do
    n = Nx.size(h)
    pad = next_pow2(n)
    spectrum = h |> pad_to(pad) |> Nx.fft() |> Nx.abs()
    half = div(pad, 2)
    magnitudes = Nx.to_flat_list(Nx.slice_along_axis(spectrum, 0, half, axis: 0))

    freqs =
      magnitudes
      |> Enum.with_index()
      |> Enum.map(fn {_magnitude, index} -> index * sample_rate / pad end)

    centroid = weighted_centroid(magnitudes, freqs)
    tilt = spectral_tilt(magnitudes, freqs)
    flatness = spectral_flatness(magnitudes)
    peaks = resonant_peaks(magnitudes, freqs)

    %SpectrumSummary{
      centroid_hz: centroid,
      tilt_db_per_octave: tilt,
      flatness: flatness,
      resonance_peaks: peaks
    }
  end

  defp weighted_centroid(magnitudes, freqs) do
    weight = Enum.reduce(magnitudes, 0.0, &(&1 + &2))

    if weight <= 1.0e-12 do
      0.0
    else
      magnitudes
      |> Enum.zip(freqs)
      |> Enum.reduce(0.0, fn {magnitude, frequency}, sum -> sum + magnitude * frequency end)
      |> Kernel./(weight)
    end
  end

  defp spectral_tilt(magnitudes, freqs) do
    points =
      magnitudes
      |> Enum.zip(freqs)
      |> Enum.filter(fn
        {magnitude, frequency} ->
          magnitude > 1.0e-12 and frequency >= 63 and frequency <= 16_000
      end)

    if length(points) < 2 do
      0.0
    else
      {sum_x, sum_y, sum_xy, sum_xx, count} =
        Enum.reduce(points, {0.0, 0.0, 0.0, 0.0, 0}, fn {magnitude, frequency},
                                                        {sx, sy, sxy, sxx, n} ->
          x = :math.log2(frequency / 63)
          y = 20 * :math.log10(magnitude)
          {sx + x, sy + y, sxy + x * y, sxx + x * x, n + 1}
        end)

      denom = count * sum_xx - sum_x * sum_x
      if abs(denom) < 1.0e-12, do: 0.0, else: (count * sum_xy - sum_x * sum_y) / denom
    end
  end

  defp spectral_flatness(magnitudes) do
    positive = Enum.filter(magnitudes, &(&1 > 1.0e-12))

    if positive == [] do
      0.0
    else
      arithmetic = Enum.sum(positive) / length(positive)
      geometric = :math.exp(Enum.sum(Enum.map(positive, &:math.log/1)) / length(positive))
      if arithmetic <= 1.0e-12, do: 0.0, else: geometric / arithmetic
    end
  end

  defp resonant_peaks(magnitudes, freqs) do
    peak_magnitude = Enum.max(magnitudes, fn -> 1.0e-12 end)

    magnitudes
    |> Enum.zip(freqs)
    |> Enum.chunk_every(3, 1, :discard)
    |> Enum.reduce([], fn [{left, _}, {magnitude, frequency}, {right, _}], peaks ->
      if magnitude > left and magnitude > right do
        db = 20 * :math.log10(max(magnitude / peak_magnitude, 1.0e-12))
        [{frequency, db} | peaks]
      else
        peaks
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(fn {_frequency, db} -> db end, :desc)
    |> Enum.take(8)
  end

  defp pad_to(tensor, target) do
    current = Nx.size(tensor)
    Nx.pad(tensor, 0.0, [{0, target - current, 0}])
  end

  defp next_pow2(n), do: :math.pow(2, Float.ceil(:math.log2(n))) |> round()
end
