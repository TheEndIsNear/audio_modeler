defmodule AudioModeler.IR.Levels do
  @moduledoc "RMS, peak, true-peak estimate, crest factor, and DC metrics."

  @enforce_keys [
    :rms_dbfs,
    :peak_dbfs,
    :true_peak_dbfs,
    :crest_db,
    :dc_offset,
    :clipped_samples,
    :clipping_ratio
  ]
  defstruct [
    :rms_dbfs,
    :peak_dbfs,
    :true_peak_dbfs,
    :crest_db,
    :dc_offset,
    :clipped_samples,
    :clipping_ratio
  ]

  @type t :: %__MODULE__{
          rms_dbfs: float(),
          peak_dbfs: float(),
          true_peak_dbfs: float(),
          crest_db: float(),
          dc_offset: float(),
          clipped_samples: non_neg_integer(),
          clipping_ratio: float()
        }
end
