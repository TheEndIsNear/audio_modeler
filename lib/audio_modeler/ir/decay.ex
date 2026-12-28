defmodule AudioModeler.IR.Decay do
  @moduledoc """
  Energy Decay Curve (Schroeder backward integration) and decay-slope fitting.

  The EDC is computed as the reverse cumulative sum of the squared impulse
  response, normalized to 0 dB at the direct arrival:

      edc(t) = 10 * log10( sum_{tau >= t} h(tau)^2 / total_energy )

  Decay times (EDT/T20/T30) are obtained by a least-squares line fit over the
  standard dB windows and extrapolating the slope to a 60 dB decay.
  """

  alias AudioModeler.IR.Loader

  @doc """
  Detects the direct-sound onset as the index of peak absolute amplitude.

  This is a robust starting point for small/medium IRs; it can be refined later
  with a threshold-before-peak strategy.
  """
  @spec onset_index(Nx.Tensor.t()) :: non_neg_integer()
  def onset_index(h) do
    h
    |> Nx.abs()
    |> Nx.argmax()
    |> Nx.to_number()
  end

  @doc """
  Computes the normalized Energy Decay Curve in dB for a mono IR tensor.

  Returns a `{frames}` tensor aligned to the direct-sound onset (samples before
  the onset are dropped).
  """
  @spec edc_db(Nx.Tensor.t()) :: Nx.Tensor.t()
  def edc_db(h) do
    onset = onset_index(h)
    aligned = h[onset..-1//1]

    energy = Nx.pow(aligned, 2)
    total = Nx.sum(energy)

    reversed = Nx.reverse(energy)
    cumulative = Nx.cumulative_sum(reversed)
    edc = Nx.reverse(cumulative)

    normalized = Nx.divide(edc, Nx.add(total, 1.0e-20))

    normalized
    |> Nx.max(1.0e-12)
    |> Nx.log10()
    |> Nx.multiply(10.0)
  end

  @doc """
  Fits a decay time over a dB window `[upper_db, lower_db]` of an EDC.

  `sample_rate` is used to convert the fitted slope (dB/sample) into seconds.
  Returns a map with the extrapolated 60 dB decay time (`:seconds`), the fit
  quality (`:r2`), and the usable dynamic range flag (`:reliable?`).
  """
  @spec fit(Nx.Tensor.t(), pos_integer(), number(), number()) :: map()
  def fit(edc_db, sample_rate, upper_db, lower_db) do
    edc = Nx.to_flat_list(edc_db)
    n = length(edc)

    points =
      edc
      |> Enum.with_index()
      |> Enum.filter(fn {db, _i} -> db <= upper_db and db >= lower_db end)

    case points do
      [] ->
        %{seconds: nil, r2: 0.0, reliable?: false, span_db: upper_db - lower_db}

      _ ->
        {slope, intercept, r2} = least_squares(points)
        decay_time = decay_seconds(slope, sample_rate)
        min_db = edc |> List.last()
        reliable? = r2 >= 0.95 and min_db <= lower_db - 5.0 and n > 0

        %{
          seconds: decay_time,
          r2: r2,
          reliable?: reliable?,
          slope_db_per_s: slope && slope * sample_rate,
          intercept: intercept,
          span_db: upper_db - lower_db
        }
    end
  end

  @doc """
  Convenience wrapper returning EDT, T20 and T30 for a mono IR.
  """
  @spec reverberation_times(Nx.Tensor.t(), pos_integer()) :: %{
          edt: map(),
          t20: map(),
          t30: map()
        }
  def reverberation_times(h, sample_rate) do
    edc = edc_db(h)

    %{
      edt: fit(edc, sample_rate, 0.0, -10.0),
      t20: fit(edc, sample_rate, -5.0, -25.0),
      t30: fit(edc, sample_rate, -5.0, -35.0)
    }
  end

  @doc "Reverberation times computed directly from a loaded IR (mono mix)."
  @spec reverberation_times(Loader.t()) :: map()
  def reverberation_times(%Loader{} = ir) do
    reverberation_times(Loader.mono(ir), ir.sample_rate)
  end

  defp decay_seconds(nil, _sample_rate), do: nil
  defp decay_seconds(slope, _sample_rate) when slope >= 0.0, do: nil

  defp decay_seconds(slope, sample_rate) do
    # slope is dB per sample (negative). Time for 60 dB decay in seconds.
    samples_for_60 = -60.0 / slope
    samples_for_60 / sample_rate
  end

  # Ordinary least squares over {y, x} point tuples. Returns {slope, intercept, r2}.
  defp least_squares(points) do
    n = length(points)
    xs = Enum.map(points, fn {_y, x} -> x * 1.0 end)
    ys = Enum.map(points, fn {y, _x} -> y end)

    mean_x = Enum.sum(xs) / n
    mean_y = Enum.sum(ys) / n

    {sxy, sxx} =
      points
      |> Enum.reduce({0.0, 0.0}, fn {y, x}, {sxy, sxx} ->
        dx = x - mean_x
        {sxy + dx * (y - mean_y), sxx + dx * dx}
      end)

    cond do
      sxx == 0.0 ->
        {nil, mean_y, 0.0}

      true ->
        slope = sxy / sxx
        intercept = mean_y - slope * mean_x

        ss_tot = ys |> Enum.map(fn y -> (y - mean_y) * (y - mean_y) end) |> Enum.sum()

        ss_res =
          points
          |> Enum.map(fn {y, x} ->
            pred = slope * x + intercept
            (y - pred) * (y - pred)
          end)
          |> Enum.sum()

        r2 = if ss_tot == 0.0, do: 0.0, else: 1.0 - ss_res / ss_tot
        {slope, intercept, r2}
    end
  end
end
