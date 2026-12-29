defmodule AudioModeler.Auralize.SourceTest do
  use ExUnit.Case, async: false

  alias AudioModeler.Auralize.Source
  alias AudioModeler.IR.WavEncoder

  defp write_wav(sr, seconds \\ 0.25) do
    n = round(seconds * sr)
    t = Nx.multiply(Nx.iota({n}, type: :f32), 1.0 / sr)
    sig = Nx.sin(Nx.multiply(t, 2.0 * :math.pi() * 440.0))
    path = Path.join(System.tmp_dir!(), "src_#{System.unique_integer([:positive])}.wav")
    File.write!(path, WavEncoder.encode(sig, sr))
    {path, n}
  end

  test "synthetic sources are always valid" do
    assert Source.valid?("clicks")
    assert Source.valid?("groove")
    refute Source.valid?("nope")
  end

  test "imports an uploaded source and lists it" do
    {path, _n} = write_wav(44_100)
    on_exit(fn -> File.rm(path) end)

    {:ok, id} = Source.import_file(path, "My Take!.wav")
    on_exit(fn -> File.rm(Path.join(Source.dir(), String.replace_prefix(id, "upload:", ""))) end)

    assert String.starts_with?(id, "upload:")
    assert Source.valid?(id)
    assert Enum.any?(Source.all(), &(&1.id == id))
  end

  test "resamples to the requested rate and peak-normalizes" do
    {path, n} = write_wav(44_100)
    on_exit(fn -> File.rm(path) end)

    {:ok, id} = Source.import_file(path, "resample.wav")
    on_exit(fn -> File.rm(Path.join(Source.dir(), String.replace_prefix(id, "upload:", ""))) end)

    # Same rate is an identity in length.
    assert Nx.size(Source.signal(id, 44_100)) == n

    # Up-sampling scales the length by the rate ratio.
    up = Source.signal(id, 48_000)
    assert_in_delta Nx.size(up), round(n * 48_000 / 44_100), 2

    peak = up |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number()
    assert peak <= 0.9 + 1.0e-6
  end

  test "rejects non-WAV uploads" do
    path = Path.join(System.tmp_dir!(), "bad_#{System.unique_integer([:positive])}.wav")
    File.write!(path, "not audio")
    on_exit(fn -> File.rm(path) end)

    assert {:error, _} = Source.import_file(path, "bad.wav")
  end
end
