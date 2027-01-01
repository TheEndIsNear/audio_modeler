defmodule AudioModeler.IR.SignalMetrics do
  @moduledoc "Level, dynamics, clipping, and stereo measurements for an impulse response."

  alias AudioModeler.IR.StereoMetrics

  def levels(h) do
    values = Nx.to_flat_list(h)
    count = max(length(values), 1)

    peak = values |> Enum.map(&abs/1) |> Enum.max(fn -> 0.0 end)
    rms = :math.sqrt(Enum.reduce(values, 0.0, fn v, sum -> sum + v * v end) / count)

    dc = Enum.sum(values) / count
    clipped = Enum.count(values, &(&1 >= 0.999 or &1 <= -0.999))

    rms_db = amp_to_db(rms)
    peak_db = amp_to_db(peak)

    %AudioModeler.IR.Levels{
      rms_dbfs: rms_db,
      peak_dbfs: peak_db,
      true_peak_dbfs: true_peak_db(values, peak_db),
      crest_db: peak_db - rms_db,
      dc_offset: dc,
      clipped_samples: clipped,
      clipping_ratio: clipped / count
    }
  end

  def stereo(left, right) do
    left_values = Nx.to_flat_list(left)
    right_values = Nx.to_flat_list(right)
    pairs = Enum.zip(left_values, right_values)

    if pairs == [] do
      %StereoMetrics{phase_correlation: 1.0, width: 0.0, mid_db: -96.0, side_db: -96.0}
    else
      mids = Enum.map(pairs, fn {l, r} -> (l + r) / 2 end)
      sides = Enum.map(pairs, fn {l, r} -> (l - r) / 2 end)

      mid_rms = rms(mids)
      side_rms = rms(sides)
      correlation = phase_correlation(pairs)
      width = if mid_rms > 1.0e-12, do: side_rms / mid_rms, else: 0.0

      %StereoMetrics{
        phase_correlation: correlation,
        width: clamp(width, 0.0, 4.0),
        mid_db: amp_to_db(mid_rms),
        side_db: amp_to_db(side_rms)
      }
    end
  end

  defp true_peak_db(values, peak_db) do
    interpolated_peak =
      values
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.reduce(peak_db |> db_to_amp(), fn [a, b], max_peak ->
        midpoint = (a + b) / 2
        quarter_up = (3 * a + b) / 4
        quarter_down = (a + 3 * b) / 4

        [abs(a), abs(b), abs(midpoint), abs(quarter_up), abs(quarter_down)]
        |> Enum.max(fn -> max_peak end)
        |> max(max_peak)
      end)

    amp_to_db(max(interpolated_peak, 1.0e-12)) |> max(peak_db)
  end

  defp db_to_amp(db), do: :math.pow(10.0, db / 20.0)

  defp phase_correlation(pairs) do
    {sum_lr, sum_l2, sum_r2} =
      Enum.reduce(pairs, {0.0, 0.0, 0.0}, fn {l, r}, {lr, l2, r2} ->
        {lr + l * r, l2 + l * l, r2 + r * r}
      end)

    if sum_l2 <= 1.0e-20 or sum_r2 <= 1.0e-20 do
      1.0
    else
      denom = :math.sqrt(max(sum_l2 * sum_r2, 1.0e-20))
      clamp(sum_lr / denom, -1.0, 1.0)
    end
  end

  defp rms(values) do
    count = max(length(values), 1)
    :math.sqrt(Enum.reduce(values, 0.0, fn v, sum -> sum + v * v end) / count)
  end

  defp amp_to_db(value) when value == 0.0, do: -96.0
  defp amp_to_db(value), do: max(20.0 * :math.log10(abs(value)), -96.0)

  defp clamp(value, lo, hi), do: value |> max(lo) |> min(hi)
end
