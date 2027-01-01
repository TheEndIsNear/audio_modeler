defmodule AudioModeler.IR.MetricsTest do
  use ExUnit.Case, async: true

  alias AudioModeler.IR.Metrics
  alias AudioModeler.IR.Metrics.Clarity

  doctest Clarity

  test "clarity returns a Clarity struct" do
    impulse = Nx.tensor([1.0, 0.5, 0.25, 0.125])

    assert %Clarity{} = Metrics.clarity(impulse, 48_000)
  end

  test "EQ suggestions include narrow resonant notches" do
    bands = [
      %AudioModeler.IR.Bands.Band{
        center: 250,
        rt60: 0.5,
        reliable?: true,
        r2: 0.98,
        energy_db: -3.0
      }
    ]

    peaks = [{125.0, -3.0}, {250.0, -2.0}]
    suggestion = AudioModeler.IR.EQ.suggest(bands, peaks)

    resonance = Enum.find(suggestion.bands, &(&1.center == 125 or &1.center == 250))

    assert resonance
    assert resonance.q >= 6.0
    assert resonance.gain_db <= -2.0
  end

  test "clarity struct exposes all expected fields" do
    clarity = %Clarity{c50: 3.0, c80: 5.0, d50: 0.67, ts: 0.04}

    assert clarity.c50 == 3.0
    assert clarity.c80 == 5.0
    assert clarity.d50 == 0.67
    assert clarity.ts == 0.04
  end
end
