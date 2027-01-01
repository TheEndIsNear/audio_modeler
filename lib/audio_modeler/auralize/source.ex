defmodule AudioModeler.Auralize.Source do
  @moduledoc """
  Resolves a "dry source" id to a mono `f32` signal at a requested sample rate.

  A source is either one of the synthesized signals from
  `AudioModeler.Auralize.Synth` (`"clicks"`, `"groove"`) or a user-uploaded WAV
  stored under `dir/0` and referenced as `"upload:NAME.wav"`.

  Uploaded files are loaded, collapsed to mono, linearly resampled to the
  requested rate (so they match the impulse response they'll be convolved with),
  trimmed to a bounded length, and peak-normalized.
  """

  alias AudioModeler.Auralize.SourceDescription
  alias AudioModeler.Auralize.Synth
  alias AudioModeler.IR.Loader

  @prefix "upload:"
  # Cap uploaded sources so a long file can't blow up convolution cost.
  @max_seconds 8.0

  @doc "Absolute path to the uploaded-sources directory."
  @spec dir() :: Path.t()
  def dir, do: Application.app_dir(:audio_modeler, "priv/data/sources")

  @doc "The synthesized sources."
  @spec synthetic() :: [SourceDescription.t()]
  def synthetic, do: Synth.sources()

  @doc "Uploaded sources, sorted by name."
  @spec uploaded() :: [SourceDescription.t()]
  def uploaded do
    case File.ls(dir()) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.ends_with?(String.downcase(&1), ".wav"))
        |> Enum.sort()
        |> Enum.map(fn name ->
          %SourceDescription{id: @prefix <> name, name: pretty(name), desc: "Uploaded audio"}
        end)

      {:error, _} ->
        []
    end
  end

  @doc "All selectable sources: synthesized first, then uploaded."
  @spec all() :: [SourceDescription.t()]
  def all, do: synthetic() ++ uploaded()

  @doc "Whether `id` names a known synthesized or uploaded source."
  @spec valid?(String.t()) :: boolean()
  def valid?(@prefix <> name), do: File.exists?(Path.join(dir(), safe(name)))
  def valid?(id), do: Synth.valid?(id)

  @doc "Resolves source `id` to a 1-D `f32` tensor at `sample_rate`."
  @spec signal(String.t(), pos_integer()) :: Nx.Tensor.t()
  def signal(@prefix <> name, sample_rate) do
    {:ok, loaded} = Loader.load(Path.join(dir(), safe(name)))

    loaded
    |> Loader.mono()
    |> resample(loaded.sample_rate, sample_rate)
    |> trim(sample_rate)
    |> normalize()
  end

  def signal(id, sample_rate), do: Synth.signal(id, sample_rate)

  @doc """
  Imports an uploaded source from `src_path`, validating it as a WAV and copying
  it under a sanitized, collision-free name. Returns `{:ok, source_id}`.
  """
  @spec import_file(Path.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def import_file(src_path, original_name) do
    with {:ok, _loaded} <- Loader.load(src_path) do
      name = available_name(original_name)
      dest = Path.join(dir(), name)

      File.mkdir_p!(dir())

      case File.cp(src_path, dest) do
        :ok -> {:ok, @prefix <> name}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # ---- internals ----------------------------------------------------------

  # Linear-interpolation resampling. Same rate is an identity.
  defp resample(x, sr, sr), do: x

  defp resample(x, sr_in, sr_out) do
    n_in = Nx.size(x)
    n_out = max(round(n_in * sr_out / sr_in), 1)

    pos = Nx.multiply(Nx.iota({n_out}, type: :f32), sr_in / sr_out)
    i0 = Nx.floor(pos)
    frac = Nx.subtract(pos, i0)

    i0i = i0 |> Nx.as_type(:s64) |> Nx.clip(0, n_in - 1)
    i1i = i0i |> Nx.add(1) |> Nx.clip(0, n_in - 1)

    v0 = Nx.take(x, i0i)
    v1 = Nx.take(x, i1i)

    Nx.add(v0, Nx.multiply(Nx.subtract(v1, v0), frac))
  end

  defp trim(x, sample_rate) do
    max_n = round(@max_seconds * sample_rate)

    if Nx.size(x) > max_n, do: x[0..(max_n - 1)], else: x
  end

  defp normalize(x) do
    peak = x |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() |> max(1.0e-9)
    Nx.multiply(x, 0.9 / peak)
  end

  defp available_name(original_name) do
    base =
      original_name
      |> Path.basename()
      |> Path.rootname()
      |> String.replace(~r/[^a-zA-Z0-9._-]+/, "_")
      |> String.trim("_")

    base = if base == "", do: "source", else: base
    dedupe(base, ".wav", 0)
  end

  defp dedupe(base, ext, count) do
    name = if count == 0, do: base <> ext, else: "#{base}_#{count}#{ext}"

    if File.exists?(Path.join(dir(), name)), do: dedupe(base, ext, count + 1), else: name
  end

  # Guard against path traversal in an id coming from the URL.
  defp safe(name), do: Path.basename(name)

  defp pretty(name) do
    name
    |> Path.rootname()
    |> String.replace(~r/[_-]+/, " ")
    |> String.trim()
  end
end
