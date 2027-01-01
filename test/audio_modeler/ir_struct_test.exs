defmodule AudioModeler.IRStructTest do
  use ExUnit.Case, async: true

  alias AudioModeler.Auralize.SourceDescription
  alias AudioModeler.IR.Bands.Band
  alias AudioModeler.IR.Decay.Fit
  alias AudioModeler.IR.Decay.Times
  alias AudioModeler.IR.EQ.Suggestion
  alias AudioModeler.IR.Metrics.Clarity
  alias AudioModeler.IR.Profile.FrequencyAnalysis
  alias AudioModeler.IR.Profile.Point
  alias AudioModeler.IR.Spectrogram.Result

  test "IR characterization structs expose expected fields" do
    fit = %Fit{seconds: 1.2, r2: 0.98, reliable?: true, span_db: 30.0}
    times = %Times{edt: fit, t20: fit, t30: fit}
    band = %Band{center: 250, rt60: 1.2, reliable?: true, r2: 0.98, energy_db: -3.0}
    spectrogram = %Result{cells: [[-20.0]], freqs: [250.0], times: [0.0], rows: 1, cols: 1}

    assert times.t30.seconds == 1.2
    assert band.center == 250
    assert spectrogram.rows == 1
  end

  test "EQ suggestion is a struct containing filter structs" do
    hpf = %AudioModeler.Filter.Cut{on: true, freq: 80.0}
    lpf = %AudioModeler.Filter.Cut{on: true, freq: 16_000.0}

    suggestion = %Suggestion{bands: [], hpf: hpf, lpf: lpf, summary: "Test"}

    assert %Suggestion{} = suggestion
    assert suggestion.hpf.freq == 80.0
    assert suggestion.lpf.freq == 16_000.0
  end

  test "frequency analysis and chart points are structs" do
    analysis = %FrequencyAnalysis{
      name: "room.wav",
      sample_rate: 48_000,
      nyquist: 24_000,
      bands: [],
      eq: %Suggestion{
        bands: [],
        hpf: %AudioModeler.Filter.Cut{on: false, freq: 80.0},
        lpf: %AudioModeler.Filter.Cut{on: false, freq: 16_000.0},
        summary: "Test"
      },
      spectrogram: %Result{cells: [], freqs: [], times: [], rows: 0, cols: 0}
    }

    point = %Point{t: 0.0, v: 0.0}
    assert %Point{} = point
    assert analysis.nyquist == 24_000
  end

  test "Auralize source metadata and clarity use structs" do
    source = %SourceDescription{id: "clicks", name: "Click train", desc: "Test"}
    clarity = %Clarity{c50: 3.0, c80: 5.0, d50: 0.67, ts: 0.04}

    assert source.id == "clicks"
    assert clarity.c50 == 3.0
  end
end
