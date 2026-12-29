defmodule AudioModelerWeb.IRLiveTest do
  use AudioModelerWeb.ConnCase

  import Phoenix.LiveViewTest

  test "renders the overview with metric cards", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir")

    assert has_element?(view, "#profile")
    assert has_element?(view, "#ir-list")
    assert has_element?(view, "#ir-upload-form")
    assert has_element?(view, "audio[src*='/audio/ir']")
    # tooltip glossary is present for a reverberation parameter
    assert render(view) =~ "Early Decay Time"
  end

  test "navigates to the frequency page preserving the file", %{conn: conn} do
    files = AudioModeler.IR.list()
    name = hd(files).name

    {:ok, view, _html} = live(conn, ~p"/ir?file=#{name}")
    slug = String.replace(name, ~r/[^a-zA-Z0-9]+/, "-")
    assert has_element?(view, "#ir-#{slug}")
  end
end
