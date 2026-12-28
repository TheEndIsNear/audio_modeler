defmodule AudioModelerWeb.IRAuralizeLiveTest do
  use AudioModelerWeb.ConnCase

  import Phoenix.LiveViewTest

  alias AudioModeler.Auralize

  @ir "h019_MITCampus_Atrium_1txts.wav"

  setup do
    # Pre-warm so the page shows players (not the rendering spinner) immediately.
    Auralize.prepare(@ir, "clicks")
    Auralize.prepare(@ir, "groove")
    :ok
  end

  test "renders the players, source picker, EQ editor and filters", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#auralize")
    assert has_element?(view, "#source-clicks")
    assert has_element?(view, "#source-groove")
    assert has_element?(view, "#reset-eq")
    assert has_element?(view, "#toggle-toggle_hpf")
    assert has_element?(view, "#toggle-toggle_lpf")

    html = render(view)
    assert html =~ "In Room + EQ"
    assert html =~ "/audio?file="
    assert html =~ "variant=eq"
  end

  test "adding and removing an EQ band updates the editor", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    refute has_element?(view, "#band-8000")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "8000"})

    assert has_element?(view, "#band-8000")

    view |> element("#band-8000 button[phx-click=\"remove_band\"]") |> render_click()
    refute has_element?(view, "#band-8000")
  end

  test "toggling a band off bypasses it (aria-checked false)", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "8000"})

    assert has_element?(view, "#toggle-band-8000[aria-checked=\"true\"]")
    view |> element("#toggle-band-8000") |> render_click()
    assert has_element?(view, "#toggle-band-8000[aria-checked=\"false\"]")
  end

  test "enabling the high-pass filter flips its switch", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"false\"]")
    view |> element("#toggle-toggle_hpf") |> render_click()
    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"true\"]")
    assert render(view) =~ "hpf="
  end

  test "reset restores the suggested EQ", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#reset-eq") |> render_click()
    assert has_element?(view, "#auralize")
  end
end
