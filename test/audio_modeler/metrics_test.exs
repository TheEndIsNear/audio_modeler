defmodule AudioModeler.IR.MetricsTest do
  use ExUnit.Case, async: true

  alias AudioModeler.IR.Metrics
  alias AudioModeler.IR.Metrics.Clarity

  doctest Clarity

  test "clarity returns a Clarity struct" do
    impulse = Nx.tensor([1.0, 0.5, 0.25, 0.125])

    assert %Clarity{} = Metrics.clarity(impulse, 48_000)
  end

  test "clarity struct exposes all expected fields" do
    clarity = %Clarity{c50: 3.0, c80: 5.0, d50: 0.67, ts: 0.04}

    assert clarity.c50 == 3.0
    assert clarity.c80 == 5.0
    assert clarity.d50 == 0.67
    assert clarity.ts == 0.04
  end
end
