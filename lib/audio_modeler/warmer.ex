defmodule AudioModeler.Warmer do
  @moduledoc """
  Precomputes and persists the expensive results for an impulse response so the
  UI is instant.

  Warming an IR runs the overview analysis, the frequency analysis, and the
  suggested-EQ auralization render. Each result is memoized in
  `AudioModeler.Store` (DETS), so the work happens once — at upload time or on
  the first boot that sees the file — and every later request, including after a
  restart, is served from disk.

  Each room is warmed by its own transient child under
  `AudioModeler.WarmSupervisor` (a `DynamicSupervisor`), so several rooms warm in
  parallel. A unique `AudioModeler.WarmRegistry` key per room prevents two warm
  jobs for the same file from running at once, and every warm is idempotent:
  already-cached work short-circuits on a disk lookup.
  """

  require Logger

  alias AudioModeler.Auralize
  alias AudioModeler.IR

  @supervisor AudioModeler.WarmSupervisor
  @registry AudioModeler.WarmRegistry
  @default_source "clicks"

  @doc "Warms every IR in the library, one parallel job per room (used on boot)."
  @spec warm_all_async() :: :ok
  def warm_all_async do
    for %{name: name} <- IR.list(), do: warm_async(name)
    :ok
  end

  @doc """
  Starts a background job that warms the IR `name`, returning the child pid.

  Returns `:already_warming` if a job for the same room is already in flight.
  """
  @spec warm_async(String.t()) :: {:ok, pid()} | :already_warming | {:error, term()}
  def warm_async(name) do
    case Registry.lookup(@registry, {:warm, name}) do
      [_ | _] ->
        :already_warming

      [] ->
        case DynamicSupervisor.start_child(@supervisor, {Task, fn -> warm_once(name) end}) do
          {:ok, pid} -> {:ok, pid}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc """
  Synchronously analyzes and renders the suggested auralization for `name`,
  populating the persistent store. Each step is isolated so a failure in one
  does not skip the others, and errors are logged rather than raised.
  """
  @spec warm(String.t()) :: :ok
  def warm(name) do
    step(name, "analyze", fn -> IR.analyze(name) end)
    step(name, "analyze_frequency", fn -> IR.analyze_frequency(name) end)
    step(name, "prepare", fn -> Auralize.prepare(name, @default_source) end)
    :ok
  end

  defp step(name, label, fun) do
    case fun.() do
      {:error, reason} -> Logger.warning("warm #{label} failed for #{name}: #{inspect(reason)}")
      _ -> :ok
    end
  rescue
    error ->
      Logger.warning("warm #{label} crashed for #{name}: #{Exception.message(error)}")
      :error
  end

  # Claims the per-room registry key so duplicate concurrent warms are skipped;
  # the key is released automatically when this process exits.
  defp warm_once(name) do
    case Registry.register(@registry, {:warm, name}, nil) do
      {:ok, _} -> warm(name)
      {:error, {:already_registered, _}} -> :ok
    end
  end
end
