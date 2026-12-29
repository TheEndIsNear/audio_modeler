defmodule AudioModeler.Store do
  @moduledoc """
  Disk-backed persistent cache for expensive, deterministic computations.

  Analyzing an impulse response (reverberation times, clarity, octave bands) and
  rendering its auralized audio each cost seconds of native Nx work, and both are
  pure functions of the file's bytes. This store memoizes those results in a DETS
  table so they survive application restarts: once a room has been analyzed and
  warmed, later boots read the finished values straight off disk instead of
  recomputing them.

  Keys are arbitrary Erlang terms and should embed a `fingerprint/1` of the
  source file, so replacing a file on disk transparently invalidates its entries.

  Values must be serializable terms. Nx tensors are not plain terms, so callers
  persisting tensors serialize them with `Nx.serialize/1` first (see
  `AudioModeler.Auralize`).

  The DETS file lives at the `:store_file` application env path (defaulting to
  `priv/data/cache/store.dets`); set `:reset_store` to wipe it on boot (used in
  tests for isolation).
  """

  use GenServer

  require Logger

  @table __MODULE__

  @doc false
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Looks up `key`, returning `{:ok, value}` or `:miss`."
  @spec get(term()) :: {:ok, term()} | :miss
  def get(key) do
    case :dets.lookup(@table, key) do
      [{^key, value}] -> {:ok, value}
      _ -> :miss
    end
  rescue
    ArgumentError -> :miss
  end

  @doc "Stores `value` under `key`."
  @spec put(term(), term()) :: :ok
  def put(key, value) do
    :dets.insert(@table, {key, value})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc "Whether `key` is present without reading its (possibly large) value."
  @spec member?(term()) :: boolean()
  def member?(key) do
    :dets.member(@table, key)
  rescue
    ArgumentError -> false
  end

  @doc """
  Returns the cached value for `key`, or computes it with `fun`, stores it, and
  returns it.
  """
  @spec fetch(term(), (-> term())) :: term()
  def fetch(key, fun) do
    case get(key) do
      {:ok, value} ->
        value

      :miss ->
        value = fun.()
        put(key, value)
        value
    end
  end

  @doc """
  Like `fetch/2` but for computations that return `{:ok, value}` / `{:error,
  reason}`: only successful results are cached, and the full tagged tuple is
  returned.
  """
  @spec fetch_ok(term(), (-> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:error, term()}
  def fetch_ok(key, fun) do
    case get(key) do
      {:ok, value} ->
        {:ok, value}

      :miss ->
        case fun.() do
          {:ok, value} ->
            put(key, value)
            {:ok, value}

          other ->
            other
        end
    end
  end

  @doc """
  A cheap content fingerprint of the file at `path` (its size and mtime), folded
  into cache keys so a changed file invalidates its entries. Missing files
  fingerprint to `:missing`.
  """
  @spec fingerprint(Path.t()) :: {non_neg_integer(), integer()} | :missing
  def fingerprint(path) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{size: size, mtime: mtime}} -> {size, mtime}
      {:error, _} -> :missing
    end
  end

  # ---- GenServer ----------------------------------------------------------

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)
    path = file_path()
    File.mkdir_p!(Path.dirname(path))

    if Application.get_env(:audio_modeler, :reset_store, false) do
      File.rm(path)
    end

    case :dets.open_file(@table, file: String.to_charlist(path), type: :set, auto_save: 10_000) do
      {:ok, @table} ->
        {:ok, %{path: path}}

      {:error, reason} ->
        # A corrupt table should never take the app down; drop it and retry once.
        Logger.warning("rebuilding cache store (#{inspect(reason)})")
        File.rm(path)
        {:ok, @table} = :dets.open_file(@table, file: String.to_charlist(path), type: :set)
        {:ok, %{path: path}}
    end
  end

  @impl true
  def terminate(_reason, _state) do
    :dets.close(@table)
    :ok
  end

  defp file_path do
    Application.get_env(:audio_modeler, :store_file) ||
      Application.app_dir(:audio_modeler, "priv/data/cache/store.dets")
  end
end
