defmodule AudioModeler.AudioDiagnosticsTest do
  use ExUnit.Case, async: true

  alias AudioModeler.IR.Levels
  alias AudioModeler.IR.SignalMetrics
  alias AudioModeler.IR.SpectrumMetrics
  alias AudioModeler.IR.StereoMetrics
  alias AudioModeler.IR.SpectrumSummary

  test "level metrics return dBFS, crest, DC, and clipping data" do
    signal = Nx.tensor([0.0, 0.5, -0.5, 1.0, -1.0])

    assert %Levels{} = levels = SignalMetrics.levels(signal)
    assert levels.rms_dbfs <= 0.0
    assert levels.peak_dbfs == 0.0
    assert levels.true_peak_dbfs >= levels.peak_dbfs
    assert levels.crest_db >= 0.0
    assert levels.clipped_samples >= 2
    assert levels.clipping_ratio > 0.0
  end

  test "stereo metrics detect mono correlation and width" do
    channel = Nx.tensor([0.25, -0.5, 0.75, -0.25])

    assert %StereoMetrics{} = stereo = SignalMetrics.stereo(channel, channel)
    assert_in_delta stereo.phase_correlation, 1.0, 1.0e-6
    assert_in_delta stereo.width, 0.0, 1.0e-6
  end

  test "stereo side signal reports phase opposition" do
    left = Nx.tensor([1.0, 0.5, -0.5, -1.0])
    right = Nx.tensor([-1.0, -0.5, 0.5, 1.0])

    assert %StereoMetrics{} = stereo = SignalMetrics.stereo(left, right)
    assert_in_delta stereo.phase_correlation, -1.0, 1.0e-6
  end

  test "spectrum metrics return centroid, tilt, flatness, and peaks" do
    sample_rate = 48_000

    frequencies = Nx.iota({2048}, type: :f32) |> Nx.divide(48_000)
    signal = Nx.sin(Nx.multiply(frequencies, 2 * :math.pi() * 1000))

    assert %SpectrumSummary{} = spectrum = SpectrumMetrics.analyze(signal, sample_rate)
    assert spectrum.centroid_hz >= 0.0
    assert spectrum.flatness >= 0.0 and spectrum.flatness <= 1.0
    assert is_list(spectrum.resonance_peaks)
  end
end
