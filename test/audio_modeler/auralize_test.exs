defmodule AudioModeler.AuralizeTest do
  use ExUnit.Case, async: false

  alias AudioModeler.Auralize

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

    {:ok, custom} = Auralize.eq_wav(@ir, "clicks", [%{center: 125, gain_db: -6.0, q: 1.4}])
    assert <<"RIFF", _::binary>> = custom
    assert byte_size(custom) == byte_size(wet)
  end

  test "encode/parse EQ round-trips and drops invalid parts" do
    bands = [%{center: 125, gain_db: -6.0, q: 1.4}, %{center: 4000, gain_db: 3.0, q: 2.0}]
    assert Auralize.encode_eq(bands) == "125:-6.0:1.4,4000:3.0:2.0"
    assert Auralize.parse_eq("125:-6.0:1.4,4000:3.0:2.0") == bands
    assert Auralize.parse_eq("junk:x:y,250:-3.0:1.0") == [%{center: 250, gain_db: -3.0, q: 1.0}]
    assert Auralize.parse_eq(nil) == []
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
