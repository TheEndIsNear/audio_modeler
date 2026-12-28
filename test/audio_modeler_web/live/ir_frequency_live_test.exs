defmodule AudioModelerWeb.IRFrequencyLiveTest do
  use AudioModelerWeb.ConnCase

  import Phoenix.LiveViewTest

  test "renders the frequency analysis sections", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/frequency")

    assert has_element?(view, "#frequency")
    html = render(view)
    assert html =~ "Reverberation by Frequency"
    assert html =~ "Suggested EQ"
    assert html =~ "Time–Frequency Heatmap"
  end
end
