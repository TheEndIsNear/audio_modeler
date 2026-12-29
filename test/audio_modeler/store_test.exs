defmodule AudioModeler.StoreTest do
  use ExUnit.Case, async: false

  alias AudioModeler.Store

  test "put/get round-trips a value and reports membership" do
    key = {:test, System.unique_integer([:positive])}

    assert Store.get(key) == :miss
    refute Store.member?(key)

    assert Store.put(key, %{a: 1, b: [2, 3]}) == :ok
    assert Store.get(key) == {:ok, %{a: 1, b: [2, 3]}}
    assert Store.member?(key)
  end

  test "fetch computes once, then serves the cached value" do
    key = {:test_fetch, System.unique_integer([:positive])}
    {:ok, counter} = Agent.start_link(fn -> 0 end)

    compute = fn ->
      Agent.update(counter, &(&1 + 1))
      :computed
    end

    assert Store.fetch(key, compute) == :computed
    assert Store.fetch(key, compute) == :computed
    assert Agent.get(counter, & &1) == 1
  end

  test "fetch_ok caches only successful results" do
    key = {:test_fetch_ok, System.unique_integer([:positive])}

    assert Store.fetch_ok(key, fn -> {:error, :boom} end) == {:error, :boom}
    refute Store.member?(key)

    assert Store.fetch_ok(key, fn -> {:ok, 42} end) == {:ok, 42}
    assert Store.fetch_ok(key, fn -> {:ok, :not_called} end) == {:ok, 42}
  end

  test "fingerprint changes when a file's contents change" do
    path = Path.join(System.tmp_dir!(), "fp_#{System.unique_integer([:positive])}.bin")
    on_exit(fn -> File.rm(path) end)

    assert Store.fingerprint(path) == :missing

    File.write!(path, "one")
    first = Store.fingerprint(path)
    assert match?({_, _}, first)

    # A larger file fingerprints differently even if mtime resolution is coarse.
    File.write!(path, "one-two-three")
    refute Store.fingerprint(path) == first
  end
end
