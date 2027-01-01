defmodule AudioModeler.UITelemetry do
  @moduledoc "Privacy-safe telemetry helpers for LiveView UI interactions."

  def event(page, action, metadata \\ %{}) do
    :telemetry.execute(
      [:audio_modeler, :ui, :interaction],
      %{count: 1},
      Map.merge(metadata, %{page: page, action: action})
    )
  end

  def handle(page, action, metadata, fun) do
    event(page, action, metadata)
    fun.()
  end
end
