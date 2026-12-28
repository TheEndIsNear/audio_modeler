defmodule AudioModeler.IR.EQ do
  @moduledoc """
  Derives EQ recommendations from an octave-band analysis.

  The heuristics target the two most common room problems:

    * **Modal / reverberant build-up** – bands whose reverberation time is well
      above the room's broadband average sustain energy and cause "boom" or
      "mud". These get a suggested cut proportional to the excess decay.
    * **Energy imbalance** – bands that are much louder than their neighbours
      colour the sound; these are nudged down toward the overall balance.

  The result is a list of parametric EQ bands (frequency, gain, Q) plus a short
  textual rationale per problem band. All suggestions are gentle, musical cuts
  intended as a starting point, not a mastering-grade correction.
  """

  @doc """
  Produces EQ suggestions from the output of `AudioModeler.IR.Bands.analyze/2`.

  Returns a map with:

    * `:bands` – `[%{center, gain_db, q, reason}]` suggested cuts (gain < 0)
    * `:summary` – one-line overview of the room's tonal tendency
  """
  @spec suggest([map()]) :: %{bands: [map()], summary: String.t()}
  def suggest(bands) when is_list(bands) do
    rts = bands |> Enum.map(& &1.rt60) |> Enum.reject(&is_nil/1)
    avg_rt = if rts == [], do: nil, else: Enum.sum(rts) / length(rts)

    suggestions =
      bands
      |> Enum.map(&evaluate(&1, avg_rt))
      |> Enum.reject(&is_nil/1)

    %{bands: suggestions, summary: summary(bands, suggestions)}
  end

  defp evaluate(%{rt60: nil}, _avg_rt), do: nil
  defp evaluate(_band, nil), do: nil

  defp evaluate(%{center: center, rt60: rt, energy_db: energy_db}, avg_rt) do
    ratio = rt / max(avg_rt, 1.0e-6)

    excess_cut =
      cond do
        ratio >= 1.6 -> -4.5
        ratio >= 1.3 -> -3.0
        ratio >= 1.15 -> -1.5
        true -> 0.0
      end

    # Loud bands relative to the loudest band (energy_db is <= 0) get a nudge.
    energy_cut = if energy_db > -3.0 and center <= 500, do: -1.5, else: 0.0

    gain = Float.round(min(excess_cut + energy_cut, 0.0) * 1.0, 1)

    if gain <= -1.0 do
      %{
        center: center,
        gain_db: gain,
        q: q_for(center),
        reason: reason(center, ratio, rt)
      }
    end
  end

  defp reason(center, ratio, rt) do
    band = band_name(center)
    pct = round((ratio - 1.0) * 100)

    "#{band} (#{center} Hz) rings ~#{pct}% longer than average (#{fmt(rt)} s) — cut to reduce #{problem(center)}."
  end

  defp problem(center) when center <= 160, do: "boominess"
  defp problem(center) when center <= 500, do: "muddiness"
  defp problem(center) when center <= 2000, do: "boxiness"
  defp problem(_center), do: "harshness"

  defp band_name(center) when center <= 160, do: "Low bass"
  defp band_name(center) when center <= 500, do: "Low-mid"
  defp band_name(center) when center <= 2000, do: "Mid"
  defp band_name(center) when center <= 6000, do: "Upper-mid"
  defp band_name(_center), do: "High"

  # Lower bands get wider (lower-Q) cuts; higher bands narrower.
  defp q_for(center) when center <= 250, do: 1.0
  defp q_for(center) when center <= 1000, do: 1.4
  defp q_for(_center), do: 2.0

  defp summary(_bands, []),
    do: "Reverberation is fairly even across the spectrum — no strong EQ correction needed."

  defp summary(bands, suggestions) do
    worst = Enum.min_by(suggestions, & &1.gain_db)
    low_heavy? = Enum.any?(suggestions, &(&1.center <= 250))
    high_heavy? = Enum.any?(suggestions, &(&1.center >= 4000))

    tendency =
      cond do
        low_heavy? and high_heavy? -> "uneven low and high decay"
        low_heavy? -> "low-frequency build-up"
        high_heavy? -> "bright, long high-frequency tail"
        true -> "mid-band emphasis"
      end

    "Room shows #{tendency}; most problematic near #{worst.center} Hz. #{length(bands)} bands analyzed, #{length(suggestions)} flagged."
  end

  defp fmt(nil), do: "–"
  defp fmt(v), do: :erlang.float_to_binary(v * 1.0, decimals: 2)
end
