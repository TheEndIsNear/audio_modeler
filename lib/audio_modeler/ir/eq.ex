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

  defmodule Suggestion do
    @moduledoc "A complete EQ suggestion containing bands and cutoff filters."

    @enforce_keys [:bands, :hpf, :lpf, :summary]
    defstruct [:bands, :hpf, :lpf, :summary]

    @type t :: %__MODULE__{
            bands: [AudioModeler.Filter.Band.t()],
            hpf: AudioModeler.Filter.Cut.t(),
            lpf: AudioModeler.Filter.Cut.t(),
            summary: String.t()
          }
  end

  @type t :: Suggestion.t()

  @doc """
  Produces EQ suggestions from the output of `AudioModeler.IR.Bands.analyze/2`.

  Returns a map with:

    * `:bands` – `[AudioModeler.Filter.Band.t()]` suggested cuts (gain < 0)
    * `:hpf` – `AudioModeler.Filter.Cut.t()` a high-pass is always recommended to clear
      sub-audible rumble below the room's lowest useful octave; it opens higher
      when the low end rings long, to rein in boom
    * `:lpf` – `AudioModeler.Filter.Cut.t()` an *optional* low-pass; it is only switched
      on when the top octaves ring long enough to sound bright or harsh,
      otherwise it stays off (but available) so the air isn't needlessly dulled
    * `:summary` – one-line overview of the room's tonal tendency
  """
  @spec suggest([AudioModeler.IR.Bands.Band.t()], [{float(), float()}]) :: Suggestion.t()
  def suggest(bands, resonance_peaks) when is_list(bands) and is_list(resonance_peaks) do
    rts = bands |> Enum.map(& &1.rt60) |> Enum.reject(&is_nil/1)
    avg_rt = if rts == [], do: nil, else: Enum.sum(rts) / length(rts)

    octave_suggestions =
      bands
      |> Enum.map(&evaluate(&1, avg_rt))
      |> Enum.reject(&is_nil/1)

    resonance_suggestions = resonance_suggestions(resonance_peaks)

    suggestions =
      (octave_suggestions ++ resonance_suggestions)
      |> Enum.uniq_by(&(round(&1.center / 5) * 5))
      |> Enum.sort_by(& &1.center)

    %Suggestion{
      bands: suggestions,
      hpf: suggest_hpf(bands, avg_rt),
      lpf: suggest_lpf(bands, avg_rt),
      summary: summary(bands, suggestions)
    }
  end

  @spec suggest([AudioModeler.IR.Bands.Band.t()]) :: Suggestion.t()
  def suggest(bands) when is_list(bands), do: suggest(bands, [])

  # A gentle high-pass always helps by clearing the sub-audible rumble and DC
  # that convolution leaves below the lowest meaningful octave. It opens higher
  # when the low end rings long, to tighten boom.
  defp resonance_suggestions(peaks) do
    peaks
    |> Enum.filter(fn {frequency, db} ->
      frequency >= 20.0 and frequency <= 20_000.0 and db >= -12.0
    end)
    |> Enum.sort_by(fn {_frequency, db} -> db end, :desc)
    |> Enum.take(6)
    |> Enum.map(fn {frequency, db} ->
      gain =
        cond do
          db >= -3.0 -> -6.0
          db >= -6.0 -> -4.0
          db >= -12.0 -> -2.5
          true -> -2.0
        end

      %AudioModeler.Filter.Band{
        center: round(frequency),
        gain_db: gain,
        q: 8.0,
        reason:
          "Narrow resonant peak near #{round(frequency)} Hz (#{fmt(db)} dB below the spectrum peak)."
      }
    end)
  end

  defp suggest_hpf(bands, avg_rt) do
    freq =
      case low_ratio(bands, avg_rt) do
        r when r >= 1.3 -> 50.0
        r when r >= 1.15 -> 40.0
        _ -> 30.0
      end

    %AudioModeler.Filter.Cut{on: true, freq: freq}
  end

  # A low-pass is optional: only worth enabling when the top octaves sustain well
  # past the room's average, which reads as brightness or harshness.
  defp suggest_lpf(bands, avg_rt) do
    case high_ratio(bands, avg_rt) do
      r when r >= 1.3 -> %AudioModeler.Filter.Cut{on: true, freq: 10_000.0}
      r when r >= 1.15 -> %AudioModeler.Filter.Cut{on: true, freq: 14_000.0}
      _ -> %AudioModeler.Filter.Cut{on: false, freq: 16_000.0}
    end
  end

  defp low_ratio(bands, avg_rt),
    do: bands |> Enum.min_by(& &1.center, fn -> nil end) |> ratio_of(avg_rt)

  defp high_ratio(bands, avg_rt),
    do: bands |> Enum.max_by(& &1.center, fn -> nil end) |> ratio_of(avg_rt)

  defp ratio_of(nil, _avg_rt), do: 1.0
  defp ratio_of(_band, nil), do: 1.0
  defp ratio_of(%AudioModeler.IR.Bands.Band{rt60: nil}, _avg_rt), do: 1.0
  defp ratio_of(%AudioModeler.IR.Bands.Band{rt60: rt}, avg_rt), do: rt / max(avg_rt, 1.0e-6)

  defp evaluate(%AudioModeler.IR.Bands.Band{rt60: nil}, _avg_rt), do: nil
  defp evaluate(_band, nil), do: nil

  defp evaluate(
         %AudioModeler.IR.Bands.Band{center: center, rt60: rt, energy_db: energy_db},
         avg_rt
       ) do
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
      %AudioModeler.Filter.Band{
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

  defp fmt(v), do: :erlang.float_to_binary(v * 1.0, decimals: 2)
end
