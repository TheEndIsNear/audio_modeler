defmodule AudioModeler.IR.Metrics do
  @moduledoc """
  Early/late energy-ratio clarity metrics derived from an impulse response.

  All metrics are computed from the IR aligned to its direct-sound onset:

    * `C50` / `C80` – clarity (dB), early energy within 50/80 ms vs. the rest.
    * `D50` – definition (0..1), early-to-total energy ratio.
    * `Ts` – centre time (seconds), the energy-weighted mean arrival time.
  """

  alias AudioModeler.IR.Decay
  alias AudioModeler.IR.Loader

  defmodule Clarity do
    @moduledoc """
    Early/late energy-ratio clarity metrics for an impulse response.

    `c50` and `c80` are in dB, `d50` is a 0..1 ratio, and `ts` is centre time
    in seconds.

    ## Example

        iex> %AudioModeler.IR.Metrics.Clarity{c50: 3.0, c80: 5.0, d50: 0.67, ts: 0.04}
        %AudioModeler.IR.Metrics.Clarity{c50: 3.0, c80: 5.0, d50: 0.67, ts: 0.04}

    """

    @enforce_keys [:c50, :c80, :d50, :ts]
    defstruct [:c50, :c80, :d50, :ts]

    @type t :: %__MODULE__{
            c50: float(),
            c80: float(),
            d50: float(),
            ts: float()
          }
  end

  @doc """
  Computes clarity metrics for a mono IR tensor at the given `sample_rate`.
  """
  @spec clarity(Nx.Tensor.t(), pos_integer()) :: Clarity.t()
  def clarity(h, sample_rate) do
    onset = Decay.onset_index(h)
    aligned = h[onset..-1//1]
    energy = Nx.pow(aligned, 2)

    total = energy |> Nx.sum() |> Nx.to_number()
    total = max(total, 1.0e-20)

    i50 = ms_to_samples(50, sample_rate)
    i80 = ms_to_samples(80, sample_rate)

    e50 = early_energy(energy, i50)
    e80 = early_energy(energy, i80)

    %Clarity{
      c50: 10.0 * :math.log10(safe_ratio(e50, total - e50)),
      c80: 10.0 * :math.log10(safe_ratio(e80, total - e80)),
      d50: e50 / total,
      ts: center_time(energy, sample_rate, total)
    }
  end

  @doc "Clarity metrics computed directly from a loaded IR (mono mix)."
  @spec clarity(Loader.t()) :: Clarity.t()
  def clarity(%Loader{} = ir), do: clarity(Loader.mono(ir), ir.sample_rate)

  defp early_energy(energy, boundary) do
    frames = Nx.size(energy)
    last = min(boundary, frames) - 1

    if last < 0 do
      0.0
    else
      energy[0..last//1] |> Nx.sum() |> Nx.to_number()
    end
  end

  defp center_time(energy, sample_rate, total) do
    frames = Nx.size(energy)
    times = Nx.multiply(Nx.iota({frames}, type: :f32), 1.0 / sample_rate)
    weighted = energy |> Nx.multiply(times) |> Nx.sum() |> Nx.to_number()
    weighted / total
  end

  defp ms_to_samples(ms, sample_rate), do: round(ms / 1000.0 * sample_rate)

  defp safe_ratio(_num, den) when den <= 0.0, do: 1.0e12
  defp safe_ratio(num, den), do: max(num, 1.0e-20) / den
end
