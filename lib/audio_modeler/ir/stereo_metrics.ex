defmodule AudioModeler.IR.StereoMetrics do
  @moduledoc "Phase correlation and stereo-width measurements."

  @enforce_keys [:phase_correlation, :width, :mid_db, :side_db]
  defstruct [:phase_correlation, :width, :mid_db, :side_db]

  @type t :: %__MODULE__{
          phase_correlation: float(),
          width: float(),
          mid_db: float(),
          side_db: float()
        }
end
