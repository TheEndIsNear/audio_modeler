defmodule AudioModeler.Telemetry do
  @moduledoc "Central helpers for timing IR characterization and Auralize rendering."

  def span(event_prefix, metadata, fun) when is_list(event_prefix) do
    start_time = System.monotonic_time()
    :telemetry.execute(event_prefix ++ [:start], %{system_time: System.system_time()}, metadata)

    try do
      result = fun.()

      :telemetry.execute(
        event_prefix ++ [:stop],
        %{duration: System.monotonic_time() - start_time},
        Map.merge(metadata, %{result: result_status(result)})
      )

      result
    rescue
      error ->
        stacktrace = __STACKTRACE__

        :telemetry.execute(
          event_prefix ++ [:exception],
          %{duration: System.monotonic_time() - start_time},
          Map.merge(metadata, %{
            kind: :error,
            reason: error,
            stacktrace: stacktrace
          })
        )

        reraise error, stacktrace
    catch
      kind, reason ->
        :telemetry.execute(
          event_prefix ++ [:exception],
          %{duration: System.monotonic_time() - start_time},
          Map.merge(metadata, %{kind: kind, reason: reason, stacktrace: []})
        )

        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp result_status({:ok, _}), do: :ok
  defp result_status(:ok), do: :ok
  defp result_status({:error, _}), do: :error
  defp result_status(_), do: :ok
end
