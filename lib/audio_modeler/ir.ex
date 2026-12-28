defmodule AudioModeler.IR do
  @moduledoc """
  Context for working with the bundled impulse-response library.

  IR files live under `priv/data/ir` and can be listed and analyzed through
  this module. New samples can be fetched with the `mix ir.fetch_sample` task.
  """

  alias AudioModeler.IR.Profile

  @doc "Absolute path to the bundled IR directory."
  @spec dir() :: Path.t()
  def dir do
    Application.app_dir(:audio_modeler, "priv/data/ir")
  end

  @doc "Lists available IR files as `%{name: ..., path: ...}` maps, sorted by name."
  @spec list() :: [%{name: String.t(), path: Path.t()}]
  def list do
    case File.ls(dir()) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.ends_with?(String.downcase(&1), ".wav"))
        |> Enum.sort()
        |> Enum.map(fn name -> %{name: name, path: Path.join(dir(), name)} end)

      {:error, _} ->
        []
    end
  end

  @doc "Analyzes the IR with the given file `name` from the library."
  @spec analyze(String.t()) :: {:ok, Profile.t()} | {:error, term()}
  def analyze(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      Profile.analyze(path)
    else
      {:error, :not_found}
    end
  end

  @doc """
  Runs the frequency-domain analysis (octave bands, EQ advice, spectrogram) for
  the IR with the given file `name`.
  """
  @spec analyze_frequency(String.t()) :: {:ok, map()} | {:error, term()}
  def analyze_frequency(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      Profile.analyze_frequency(path)
    else
      {:error, :not_found}
    end
  end

  @doc "Returns just the suggested EQ (bands + summary) for the IR `name`."
  @spec eq(String.t()) :: {:ok, map()} | {:error, term()}
  def eq(name) do
    path = Path.join(dir(), name)

    if File.exists?(path) do
      with {:ok, ir} <- AudioModeler.IR.Loader.load(path) do
        bands = AudioModeler.IR.Bands.analyze(ir)
        {:ok, AudioModeler.IR.EQ.suggest(bands)}
      end
    else
      {:error, :not_found}
    end
  end
end
