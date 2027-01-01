defmodule AudioModeler.IRImportTest do
  use ExUnit.Case, async: false

  alias AudioModeler.IR
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.WavEncoder

  setup do
    # A short, valid mono WAV to stand in for an uploaded IR.
    samples = Nx.tensor([0.0, 1.0, 0.5, -0.5, 0.25, 0.0], type: :f32)
    src = Path.join(System.tmp_dir!(), "upload_#{System.unique_integer([:positive])}.wav")
    File.write!(src, WavEncoder.encode(samples, 48_000))

    on_exit(fn -> File.rm(src) end)
    {:ok, src: src}
  end

  test "imports a valid WAV into the library and loads it", %{src: src} do
    {:ok, name} = IR.import_file(src, "My Room Capture!.wav")

    on_exit(fn -> File.rm(Path.join(IR.dir(), name)) end)

    assert String.ends_with?(name, ".wav")
    # Sanitized name: spaces/punctuation collapse to safe characters.
    assert name =~ ~r/^[a-zA-Z0-9._-]+\.wav$/
    assert Enum.any?(IR.list(), &(&1.name == name))
    assert {:ok, _ir} = Loader.load(Path.join(IR.dir(), name))
  end

  test "rejects a file that is not a valid WAV", %{src: src} do
    File.write!(src, "this is not audio")
    assert {:error, _reason} = IR.import_file(src, "bad.wav")
  end

  test "does not overwrite an existing file (dedupes the name)", %{src: src} do
    {:ok, first} = IR.import_file(src, "dupe.wav")
    {:ok, second} = IR.import_file(src, "dupe.wav")

    on_exit(fn ->
      File.rm(Path.join(IR.dir(), first))
      File.rm(Path.join(IR.dir(), second))
    end)

    assert first != second
  end
end
