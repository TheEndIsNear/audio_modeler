defmodule AudioModelerWeb.AudioControllerTest do
  use AudioModelerWeb.ConnCase

  @ir "h019_MITCampus_Atrium_1txts.wav"

  test "serves a WAV for a valid request", %{conn: conn} do
    conn = get(conn, ~p"/audio?file=#{@ir}&source=clicks&variant=wet")

    assert response_content_type(conn, :wav) =~ "audio/wav"
    assert <<"RIFF", _::binary>> = response(conn, 200)
  end

  test "serves the EQ variant with a custom eq parameter", %{conn: conn} do
    conn = get(conn, ~p"/audio?file=#{@ir}&source=clicks&variant=eq&eq=125:-6.0:1.4:1")

    assert response_content_type(conn, :wav) =~ "audio/wav"
    assert <<"RIFF", _::binary>> = response(conn, 200)
  end

  test "serves the EQ variant with high-pass and low-pass parameters", %{conn: conn} do
    conn = get(conn, ~p"/audio?file=#{@ir}&source=clicks&variant=eq&eq=&hpf=100&lpf=8000")

    assert response_content_type(conn, :wav) =~ "audio/wav"
    assert <<"RIFF", _::binary>> = response(conn, 200)
  end

  test "returns 400 for an unknown variant", %{conn: conn} do
    conn = get(conn, ~p"/audio?file=#{@ir}&source=clicks&variant=bogus")
    assert response(conn, 400)
  end

  test "returns 404 for an unknown file", %{conn: conn} do
    conn = get(conn, ~p"/audio?file=nope.wav&source=clicks&variant=wet")
    assert response(conn, 404)
  end

  test "serves the raw impulse response as a mono WAV", %{conn: conn} do
    conn = get(conn, ~p"/audio/ir?file=#{@ir}")

    assert response_content_type(conn, :wav) =~ "audio/wav"
    assert <<"RIFF", _::binary>> = response(conn, 200)
  end

  test "returns 404 for an unknown IR file", %{conn: conn} do
    conn = get(conn, ~p"/audio/ir?file=nope.wav")
    assert response(conn, 404)
  end
end
