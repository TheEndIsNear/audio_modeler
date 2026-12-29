defmodule AudioModeler.WarmerTest do
  use ExUnit.Case, async: false

  alias AudioModeler.IR
  alias AudioModeler.IR.WavEncoder
  alias AudioModeler.Store
  alias AudioModeler.Warmer

  setup do
    # A short but realistic decaying-noise IR (long enough for band/spectrogram
    # analysis), standing in for an uploaded capture.
    sr = 48_000
    n = round(0.35 * sr)
    t = Nx.multiply(Nx.iota({n}, type: :f32), 1.0 / sr)
    key = Nx.Random.key(7)
    {noise, _} = Nx.Random.normal(key, shape: {n})
    env = Nx.exp(Nx.multiply(t, -12.0))
    samples = noise |> Nx.multiply(env) |> Nx.multiply(0.5)

    src = Path.join(System.tmp_dir!(), "warm_src_#{System.unique_integer([:positive])}.wav")
    File.write!(src, WavEncoder.encode(samples, sr))

    {:ok, name} = IR.import_file(src, "warm_me.wav")

    on_exit(fn ->
      File.rm(src)
      File.rm(Path.join(IR.dir(), name))
    end)

    {:ok, name: name}
  end

  test "warm/1 populates the persistent store for a room", %{name: name} do
    fp = Store.fingerprint(Path.join(IR.dir(), name))

    refute Store.member?({:profile_v1, name, fp})

    assert Warmer.warm(name) == :ok

    assert Store.member?({:profile_v1, name, fp})
    assert Store.member?({:frequency_v1, name, fp})
    assert Store.member?({:ir_core_v1, fp, "clicks"})
  end

  test "warm_async/1 runs under the dynamic supervisor", %{name: name} do
    assert {:ok, pid} = Warmer.warm_async(name)
    assert is_pid(pid)

    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 30_000

    fp = Store.fingerprint(Path.join(IR.dir(), name))
    assert Store.member?({:profile_v1, name, fp})
    assert Store.member?({:ir_core_v1, fp, "clicks"})
  end

  test "warm_async/1 skips a room already in flight", %{name: name} do
    # Simulate an in-flight job by holding the registry key from the test process.
    {:ok, _} = Registry.register(AudioModeler.WarmRegistry, {:warm, name}, nil)

    assert Warmer.warm_async(name) == :already_warming
  end
end
