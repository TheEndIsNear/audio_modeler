defmodule AudioModeler.IR.Decay do
  @moduledoc """
  Energy Decay Curve (Schroeder backward integration) and decay-slope fitting.

  The EDC is computed as the reverse cumulative sum of the squared impulse
  response, normalized to 0 dB at the direct arrival:

      edc(t) = 10 * log10( sum_{tau >= t} h(tau)^2 / total_energy )

  Decay times (EDT/T20/T30) are obtained by a least-squares line fit over the
  standard dB windows and extrapolating the slope to a 60 dB decay.
  """

  import Nx.Defn

  alias AudioModeler.IR.Loader

  defmodule Fit do
    @moduledoc "A fitted reverberation decay estimate."

    @enforce_keys [:seconds, :r2, :reliable?, :span_db]
    defstruct [:seconds, :r2, :reliable?, :slope_db_per_s, :intercept, span_db: 0.0]

    @type t :: %__MODULE__{
            seconds: float() | nil,
            r2: float(),
            reliable?: boolean(),
            slope_db_per_s: float() | nil,
            intercept: float() | nil,
            span_db: float()
          }
  end

  defmodule Times do
    @moduledoc "EDT, T20, and T30 reverberation times."

    @enforce_keys [:edt, :t20, :t30]
    defstruct [:edt, :t20, :t30]

    @type t :: %__MODULE__{edt: Fit.t(), t20: Fit.t(), t30: Fit.t()}
  end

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
  @spec fit(Nx.Tensor.t(), pos_integer(), number(), number()) :: Fit.t()
  def fit(edc_db, sample_rate, upper_db, lower_db) do
    n = Nx.size(edc_db)
    stats = masked_regression(edc_db, upper_db, lower_db)

    count = Nx.to_number(stats.count)

    if count < 2 do
      %Fit{
        seconds: nil,
        r2: 0.0,
        reliable?: false,
        slope_db_per_s: nil,
        intercept: nil,
        span_db: upper_db - lower_db
      }
    else
      slope = Nx.to_number(stats.slope)
      intercept = Nx.to_number(stats.intercept)
      r2 = Nx.to_number(stats.r2)
      min_db = Nx.to_number(stats.min_db)

      decay_time = decay_seconds(slope, sample_rate)
      reliable? = r2 >= 0.95 and min_db <= lower_db - 5.0 and n > 0

      %Fit{
        seconds: decay_time,
        r2: r2,
        reliable?: reliable?,
        slope_db_per_s: slope * sample_rate,
        intercept: intercept,
        span_db: upper_db - lower_db
      }
    end
  end

  # Weighted least-squares over the samples whose EDC falls in [lower, upper],
  # computed entirely with Nx so it runs on the configured (native) backend.
  defp masked_regression(edc_db, upper_db, lower_db) do
    {count, slope, intercept, r2, min_db} =
      regression_stats(edc_db, Nx.tensor(upper_db, type: :f32), Nx.tensor(lower_db, type: :f32))

    %{count: count, slope: slope, intercept: intercept, r2: r2, min_db: min_db}
  end

  # Fused regression kernel: compiles to a single native call per EDC shape.
  defnp regression_stats(edc_db, upper, lower) do
    n = Nx.size(edc_db)
    x = Nx.iota({n}, type: :f32)

    mask =
      Nx.logical_and(edc_db <= upper, edc_db >= lower)
      |> Nx.as_type(:f32)

    count = Nx.sum(mask)
    safe = Nx.max(count, 1.0)

    sum_x = Nx.sum(mask * x)
    sum_y = Nx.sum(mask * edc_db)
    sum_xy = Nx.sum(mask * x * edc_db)
    sum_xx = Nx.sum(mask * x * x)

    denom = count * sum_xx - sum_x ** 2
    denom = Nx.select(denom == 0.0, 1.0e-12, denom)

    slope = (count * sum_xy - sum_x * sum_y) / denom
    intercept = (sum_y - slope * sum_x) / safe

    mean_y = sum_y / safe
    pred = slope * x + intercept
    ss_res = Nx.sum(mask * (edc_db - pred) ** 2)
    ss_tot = Nx.sum(mask * (edc_db - mean_y) ** 2)
    ss_tot = Nx.select(ss_tot == 0.0, 1.0e-12, ss_tot)
    r2 = 1.0 - ss_res / ss_tot

    {count, slope, intercept, r2, Nx.reduce_min(edc_db)}
  end

  @doc """
  Convenience wrapper returning EDT, T20 and T30 for a mono IR.
  """
  @spec reverberation_times(Nx.Tensor.t(), pos_integer()) :: Times.t()
  def reverberation_times(h, sample_rate) do
    edc = edc_db(h)

    %Times{
      edt: fit(edc, sample_rate, 0.0, -10.0),
      t20: fit(edc, sample_rate, -5.0, -25.0),
      t30: fit(edc, sample_rate, -5.0, -35.0)
    }
  end

  @doc "Reverberation times computed directly from a loaded IR (mono mix)."
  @spec reverberation_times(Loader.t()) :: Times.t()
  def reverberation_times(%Loader{} = ir) do
    reverberation_times(Loader.mono(ir), ir.sample_rate)
  end

  @spec decay_seconds(float(), pos_integer()) :: nil | float()
  defp decay_seconds(slope, _sample_rate) when slope >= 0.0, do: nil

  defp decay_seconds(slope, sample_rate) do
    # slope is dB per sample (negative). Time for 60 dB decay in seconds.
    samples_for_60 = -60.0 / slope
    samples_for_60 / sample_rate
  end
end
