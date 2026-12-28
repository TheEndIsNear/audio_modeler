defmodule AudioModelerWeb.IRAuralizeLiveTest do
  use AudioModelerWeb.ConnCase

  import Phoenix.LiveViewTest

  test "renders the auralization players and source picker", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize")

    assert has_element?(view, "#auralize")
    assert has_element?(view, "#source-clicks")
    assert has_element?(view, "#source-groove")
    html = render(view)
    assert html =~ "In Room + EQ"
    assert html =~ "/audio?file="
  end

  test "switching source updates the audio element ids", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize")

    view |> element("#source-groove") |> render_click()
    assert render(view) =~ "variant=wet"
  end
end
