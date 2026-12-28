defmodule AudioModeler.IRAnalysisTest do
  use ExUnit.Case, async: true

  alias AudioModeler.IR

  @long_ir "hamilton_mausoleum_stereo.wav"

  describe "long, high-SNR impulse response" do
    @describetag :analysis
    test "overview yields a reliable, physically sensible reverberation time" do
      if File.exists?(Path.join(IR.dir(), @long_ir)) do
        {:ok, profile} = IR.analyze(@long_ir)

        assert profile.sample_rate == 48_000
        # Hamilton Mausoleum is documented at ~15 s RT60.
        assert profile.reverb.t30.reliable?
        assert_in_delta profile.reverb.t30.seconds, 15.0, 3.0
      end
    end

    test "octave bands show reliable low-frequency build-up" do
      if File.exists?(Path.join(IR.dir(), @long_ir)) do
        {:ok, freq} = IR.analyze_frequency(@long_ir)

        low = Enum.find(freq.bands, &(&1.center == 125))
        high = Enum.find(freq.bands, &(&1.center == 4000))

        assert low.reliable?
        assert high.reliable?
        # Low frequencies sustain much longer than highs in a stone mausoleum.
        assert low.rt60 > high.rt60
        assert freq.eq.bands != []
      end
    end
  end
end
