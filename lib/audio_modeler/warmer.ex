defmodule AudioModeler.Warmer do
  @moduledoc """
  Precomputes and persists the expensive results for an impulse response so the
  UI is instant.

  Warming an IR runs the overview analysis, the frequency analysis, and the
  suggested-EQ auralization render. Each result is memoized in
  `AudioModeler.Store` (DETS), so the work happens once — at upload time or on
  the first boot that sees the file — and every later request, including after a
  restart, is served from disk.

  All warming runs in the background under `AudioModeler.TaskSupervisor` and is
  idempotent: already-cached rooms short-circuit on a disk lookup.
  """

  require Logger

  alias AudioModeler.Auralize
  alias AudioModeler.IR

  @default_source "clicks"

  @doc "Warms every IR in the library in the background (used on boot)."
  @spec warm_all_async() :: :ok
  def warm_all_async do
    start(fn ->
      for %{name: name} <- IR.list(), do: warm(name)
    end)

    :ok
  end

  @doc "Warms a single IR by `name` in the background (used after upload)."
  @spec warm_async(String.t()) :: :ok
  def warm_async(name) do
    start(fn -> warm(name) end)
    :ok
  end

  @doc """
  Synchronously analyzes and renders the suggested auralization for `name`,
  populating the persistent store. Errors are logged, never raised.
  """
  @spec warm(String.t()) :: :ok
  def warm(name) do
    _ = IR.analyze(name)
    _ = IR.analyze_frequency(name)
    _ = Auralize.prepare(name, @default_source)
    :ok
  rescue
    error ->
      Logger.warning("failed to warm IR #{name}: #{Exception.message(error)}")
      :ok
  end

  defp start(fun) do
    Task.Supervisor.start_child(AudioModeler.TaskSupervisor, fun)
  end
end
