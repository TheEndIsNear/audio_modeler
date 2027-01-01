defmodule AudioModeler.Auralize.SourceDescription do
  @moduledoc "Metadata describing a selectable Auralize source."

  @enforce_keys [:id, :name, :desc]
  defstruct [:id, :name, :desc]

  @type t :: %__MODULE__{id: String.t(), name: String.t(), desc: String.t()}
end
