defmodule AudioModeler.IR do
  @moduledoc """
  Context for working with the bundled impulse-response library.

  IR files live under `priv/data/ir` and can be listed and analyzed through
  this module. New samples can be fetched with the `mix ir.fetch_sample` task.
  """

  alias AudioModeler.IR.Bands
  alias AudioModeler.IR.EQ
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.Profile
  alias AudioModeler.Store
  alias AudioModeler.Warmer
  alias Elixir.File

  defmodule IRFile do
    @moduledoc "A file entry in the impulse-response library."

    @enforce_keys [:name, :path]
    defstruct [:name, :path]

    @type t :: %__MODULE__{name: String.t(), path: Path.t()}
  end

  @doc "Absolute path to the bundled IR directory."
  @spec dir() :: Path.t()
  def dir do
    Application.app_dir(:audio_modeler, "priv/data/ir")
  end

  @doc "Lists available IR files, sorted by name."
  @spec list() :: [IRFile.t()]
  def list do
    case File.ls(dir()) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.ends_with?(String.downcase(&1), ".wav"))
        |> Enum.sort()
        |> Enum.map(fn name -> %IRFile{name: name, path: Path.join(dir(), name)} end)

      {:error, _} ->
        []
    end
  end

  @doc "Analyzes the IR with the given file `name` from the library."
  @spec analyze(String.t()) :: {:ok, Profile.t()} | {:error, term()}
  def analyze(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      AudioModeler.Telemetry.span([:audio_modeler, :ir, :characterize], %{name: name}, fn ->
        Store.fetch_ok({:profile_v1, name, Store.fingerprint(path)}, fn ->
          Profile.analyze(path)
        end)
      end)
    else
      {:error, :not_found}
    end
  end

  @doc """
  Runs the frequency-domain analysis (octave bands, EQ advice, spectrogram) for
  the IR with the given file `name`.
  """
  @spec analyze_frequency(String.t()) :: {:ok, Profile.FrequencyAnalysis.t()} | {:error, term()}
  def analyze_frequency(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      AudioModeler.Telemetry.span(
        [:audio_modeler, :ir, :frequency_characterize],
        %{name: name},
        fn ->
          Store.fetch_ok({:frequency_v1, name, Store.fingerprint(path)}, fn ->
            Profile.analyze_frequency(path)
          end)
        end
      )
    else
      {:error, :not_found}
    end
  end

  @doc "Returns just the suggested EQ (bands + summary) for the IR `name`."
  @spec eq(String.t()) :: {:ok, AudioModeler.IR.EQ.Suggestion.t()} | {:error, term()}
  def eq(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      AudioModeler.Telemetry.span([:audio_modeler, :ir, :eq_characterize], %{name: name}, fn ->
        Store.fetch_ok({:eq_summary_v2, name, Store.fingerprint(path)}, fn ->
          with {:ok, ir} <- Loader.load(path) do
            bands = Bands.analyze(ir)
            {:ok, EQ.suggest(bands)}
          end
        end)
      end)
    else
      {:error, :not_found}
    end
  end

  @doc """
  Imports an uploaded IR from `src_path` into the library.

  The file is validated by actually loading it as a WAV; only on success is it
  copied into `dir/0` under a sanitized, collision-free `.wav` name. Returns
  `{:ok, stored_name}` or `{:error, reason}`.
  """
  @spec import_file(Path.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def import_file(src_path, original_name) do
    with {:ok, _ir} <- Loader.load(src_path) do
      name = available_name(original_name)
      dest = Path.join(dir(), name)

      File.mkdir_p!(dir())

      case File.cp(src_path, dest) do
        :ok ->
          if Application.get_env(:audio_modeler, :warm_on_upload, true) do
            Warmer.warm_async(name)
          end

          {:ok, name}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  # A filesystem-safe `.wav` filename that does not clash with an existing file.
  defp available_name(original_name) do
    base =
      original_name
      |> Path.basename()
      |> Path.rootname()
      |> String.replace(~r/[^a-zA-Z0-9._-]+/, "_")
      |> String.trim("_")

    base = if base == "", do: "ir", else: base
    dedupe(base, ".wav", 0)
  end

  defp dedupe(base, ext, count) do
    name = if count == 0, do: base <> ext, else: "#{base}_#{count}#{ext}"

    if File.exists?(Path.join(dir(), name)) do
      dedupe(base, ext, count + 1)
    else
      name
    end
  end
end
