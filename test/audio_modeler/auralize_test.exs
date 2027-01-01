defmodule AudioModeler.AuralizeTest do
  use ExUnit.Case, async: false

  alias AudioModeler.Auralize
  alias AudioModeler.Filter.Band
  alias AudioModeler.Filter.Spec

  @ir "h019_MITCampus_Atrium_1txts.wav"

  setup do
    Auralize.init_cache()
    :ok
  end

  test "renders valid WAV audio for the base and eq variants" do
    assert {:ok, dry} = Auralize.base_wav(@ir, "clicks", :dry)
    assert {:ok, wet} = Auralize.base_wav(@ir, "clicks", :wet)
    assert {:ok, eq} = Auralize.eq_wav(@ir, "clicks", :suggested)

    for wav <- [dry, wet, eq] do
      assert <<"RIFF", _size::little-32, "WAVE", _rest::binary>> = wav
    end
  end

  test "the in-room variant is longer than the dry source (reverb tail)" do
    {:ok, dry} = Auralize.base_wav(@ir, "clicks", :dry)
    {:ok, wet} = Auralize.base_wav(@ir, "clicks", :wet)
    assert byte_size(wet) > byte_size(dry)
  end

  test "custom EQ renders and an empty EQ matches the plain in-room render" do
    {:ok, wet} = Auralize.base_wav(@ir, "clicks", :wet)
    {:ok, flat} = Auralize.eq_wav(@ir, "clicks", [])
    assert flat == wet

    {:ok, custom} =
      Auralize.eq_wav(@ir, "clicks", [%Band{center: 125, gain_db: -6.0, q: 1.4}])

    assert <<"RIFF", _::binary>> = custom
    assert byte_size(custom) == byte_size(wet)
  end

  test "encode/parse EQ round-trips (with on/off) and drops invalid parts" do
    bands = [
      %Band{center: 125, gain_db: -6.0, q: 1.4, on: true},
      %Band{center: 4000, gain_db: 3.0, q: 2.0, on: false}
    ]

    assert Auralize.encode_eq(bands) == "125:-6:1.4:1,4000:3:2:0"
    assert Auralize.parse_eq("125:-6.0:1.4:1,4000:3.0:2.0:0") == bands

    # Legacy 3-part strings default to enabled.
    assert Auralize.parse_eq("250:-3.0:1.0") == [
             %Band{center: 250, gain_db: -3.0, q: 1.0, on: true}
           ]

    assert Auralize.parse_eq("junk:x:y,250:-3.0:1.0:1") == [
             %Band{center: 250, gain_db: -3.0, q: 1.0, on: true}
           ]

    assert Auralize.parse_eq(nil) == []
  end

  test "renders the EQ variant with high-pass and low-pass filters" do
    spec = %Spec{bands: [], hpf: 100.0, lpf: 8000.0}
    assert {:ok, wav} = Auralize.eq_wav(@ir, "clicks", spec)
    assert <<"RIFF", _::binary>> = wav
  end

  test "a bypassed band does not change the audio" do
    on = [%Band{center: 250, gain_db: -8.0, q: 1.4, on: true}]
    off = [%Band{center: 250, gain_db: -8.0, q: 1.4, on: false}]
    {:ok, wet} = Auralize.base_wav(@ir, "clicks", :wet)
    {:ok, with_on} = Auralize.eq_wav(@ir, "clicks", on)
    {:ok, with_off} = Auralize.eq_wav(@ir, "clicks", off)

    assert with_off == wet
    assert with_on != wet
  end

  test "parse_eq clamps out-of-range values" do
    [band] = Auralize.parse_eq("125:-99:50")
    assert band.gain_db == -12.0
    assert band.q == 8.0
  end

  test "rejects unknown files and sources" do
    assert {:error, :unknown_file} = Auralize.base_wav("nope.wav", "clicks", :dry)
    assert {:error, :unknown_source} = Auralize.base_wav(@ir, "nope", :dry)
    assert {:error, :unknown_file} = Auralize.eq_wav("nope.wav", "clicks", :suggested)
  end

  test "cached?/2 reflects whether the base is prepared" do
    refute Auralize.cached?("hamilton_mausoleum_stereo.wav", "groove")
    :ok = Auralize.prepare("hamilton_mausoleum_stereo.wav", "groove")
    assert Auralize.cached?("hamilton_mausoleum_stereo.wav", "groove")
  end
end
