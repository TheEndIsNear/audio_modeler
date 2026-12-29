defmodule AudioModeler.DSPPropertiesTest do
  @moduledoc """
  Property-based tests for the DSP math: filter invariants, the WAV round-trip,
  the EQ encode/parse round-trip, and the energy-decay curve's monotonicity.

  These assert the *contracts* of the math across many random inputs, rather
  than a handful of fixed examples, and StreamData shrinks any failure to a
  minimal case.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias AudioModeler.Auralize
  alias AudioModeler.Biquad
  alias AudioModeler.IR.{Decay, Loader, WavEncoder}

  @fs 48_000

  defp peaking_coeffs(gain, f0, q), do: [Biquad.peaking(gain, f0, q, @fs)]

  describe "peaking biquad" do
    property "magnitude at the center frequency equals the set gain" do
      check all(
              gain <- float(min: -12.0, max: 12.0),
              f0 <- float(min: 30.0, max: 18_000.0),
              q <- float(min: 0.3, max: 8.0),
              max_runs: 100
            ) do
        mag = Biquad.magnitude_db(peaking_coeffs(gain, f0, q), f0, @fs)
        assert_in_delta mag, gain, 0.1
      end
    end

    property "boost and cut are exact mirror images at any frequency" do
      check all(
              gain <- float(min: 0.5, max: 12.0),
              f0 <- float(min: 50.0, max: 15_000.0),
              q <- float(min: 0.3, max: 8.0),
              probe <- float(min: 20.0, max: 20_000.0),
              max_runs: 100
            ) do
        boost = Biquad.magnitude_db(peaking_coeffs(gain, f0, q), probe, @fs)
        cut = Biquad.magnitude_db(peaking_coeffs(-gain, f0, q), probe, @fs)
        assert_in_delta boost, -cut, 0.05
      end
    end

    property "zero gain is a flat (0 dB) response everywhere" do
      check all(
              f0 <- float(min: 50.0, max: 15_000.0),
              q <- float(min: 0.3, max: 8.0),
              probe <- float(min: 20.0, max: 20_000.0),
              max_runs: 50
            ) do
        assert_in_delta Biquad.magnitude_db(peaking_coeffs(0.0, f0, q), probe, @fs), 0.0, 1.0e-6
      end
    end
  end

  describe "high/low-pass filters" do
    property "high-pass passes highs and rejects lows" do
      check all(fc <- float(min: 50.0, max: 1000.0), max_runs: 60) do
        coeffs = [Biquad.highpass(fc, Biquad.filter_q(), @fs)]
        assert_in_delta Biquad.magnitude_db(coeffs, 20.0 * fc, @fs), 0.0, 0.5
        assert Biquad.magnitude_db(coeffs, fc / 8.0, @fs) < -20.0
      end
    end

    property "low-pass passes lows and rejects highs" do
      check all(fc <- float(min: 500.0, max: 1000.0), max_runs: 60) do
        coeffs = [Biquad.lowpass(fc, Biquad.filter_q(), @fs)]
        assert_in_delta Biquad.magnitude_db(coeffs, fc / 20.0, @fs), 0.0, 0.5
        assert Biquad.magnitude_db(coeffs, 8.0 * fc, @fs) < -20.0
      end
    end
  end

  property "a filter cascade's composite magnitude is order-independent" do
    check all(
            g1 <- float(min: -10.0, max: 10.0),
            g2 <- float(min: -10.0, max: 10.0),
            probe <- float(min: 20.0, max: 20_000.0),
            max_runs: 60
          ) do
      a = Biquad.peaking(g1, 250.0, 1.2, @fs)
      b = Biquad.peaking(g2, 4000.0, 2.0, @fs)

      assert_in_delta Biquad.magnitude_db([a, b], probe, @fs),
                      Biquad.magnitude_db([b, a], probe, @fs),
                      1.0e-9
    end
  end

  property "WAV encode/decode round-trips within 16-bit quantization" do
    check all(
            values <- list_of(float(min: -1.0, max: 1.0), min_length: 1, max_length: 64),
            max_runs: 60
          ) do
      tensor = Nx.tensor(values, type: :f32)
      path = Path.join(System.tmp_dir!(), "rt_#{System.unique_integer([:positive])}.wav")
      File.write!(path, WavEncoder.encode(tensor, @fs))

      {:ok, loaded} = Loader.load(path)
      File.rm(path)

      decoded = loaded |> Loader.mono() |> Nx.to_flat_list()

      Enum.zip(values, decoded)
      |> Enum.each(fn {original, got} -> assert_in_delta got, original, 2.0e-4 end)
    end
  end

  property "EQ encode/parse round-trips every band (within 2-decimal precision)" do
    frequencies = [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000]

    check all(
            centers <- uniq_list_of(member_of(frequencies), min_length: 1, max_length: 6),
            seed <- integer(),
            max_runs: 60
          ) do
      :rand.seed(:exsss, {seed, seed + 1, seed + 2})

      bands =
        centers
        |> Enum.sort()
        |> Enum.map(fn c ->
          %{
            center: c,
            gain_db: Float.round(-12.0 + :rand.uniform() * 24.0, 2),
            q: Float.round(0.3 + :rand.uniform() * 7.7, 2),
            on: :rand.uniform() > 0.5
          }
        end)

      parsed = Auralize.parse_eq(Auralize.encode_eq(bands))

      assert length(parsed) == length(bands)

      Enum.zip(bands, parsed)
      |> Enum.each(fn {a, b} ->
        assert a.center == b.center
        assert a.on == b.on
        assert_in_delta a.gain_db, b.gain_db, 0.01
        assert_in_delta a.q, b.q, 0.01
      end)
    end
  end

  property "the energy decay curve is monotonically non-increasing" do
    check all(
            values <- list_of(float(min: -1.0, max: 1.0), min_length: 8, max_length: 200),
            max_runs: 60
          ) do
      edc = values |> Nx.tensor(type: :f32) |> Decay.edc_db() |> Nx.to_flat_list()

      edc
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [a, b] -> assert b <= a + 1.0e-6 end)
    end
  end
end
