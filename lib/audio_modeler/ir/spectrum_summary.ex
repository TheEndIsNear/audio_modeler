defmodule AudioModeler.IR.SpectrumSummary do
  @moduledoc "Tone and spectral-shape measurements for an IR."

  @enforce_keys [:centroid_hz, :tilt_db_per_octave, :flatness, :resonance_peaks]
  defstruct [:centroid_hz, :tilt_db_per_octave, :flatness, :resonance_peaks]

  @type t :: %__MODULE__{
          centroid_hz: float(),
          tilt_db_per_octave: float(),
          flatness: float(),
          resonance_peaks: [{float(), float()}]
        }
end
