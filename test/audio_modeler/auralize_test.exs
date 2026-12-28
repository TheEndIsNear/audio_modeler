defmodule AudioModeler.AuralizeTest do
  use ExUnit.Case, async: false

  alias AudioModeler.Auralize

  @ir "h019_MITCampus_Atrium_1txts.wav"

  setup do
    Auralize.init_cache()
    :ok
  end

  test "renders valid WAV audio for each variant" do
    for variant <- [:dry, :wet, :eq] do
      assert {:ok, wav} = Auralize.wav(@ir, "clicks", variant)
      assert <<"RIFF", _size::little-32, "WAVE", _rest::binary>> = wav
    end
  end

  test "the in-room variant is longer than the dry source (reverb tail)" do
    {:ok, dry} = Auralize.wav(@ir, "clicks", :dry)
    {:ok, wet} = Auralize.wav(@ir, "clicks", :wet)
    assert byte_size(wet) > byte_size(dry)
  end

  test "rejects unknown files, sources and variants" do
    assert {:error, :unknown_file} = Auralize.wav("nope.wav", "clicks", :dry)
    assert {:error, :unknown_source} = Auralize.wav(@ir, "nope", :dry)
    assert {:error, :unknown_variant} = Auralize.wav(@ir, "clicks", :bogus)
  end
end
