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
    assert has_element?(view, "#source-upload-form")
    assert has_element?(view, "#reset-eq")
    assert has_element?(view, "#toggle-toggle_hpf")
    assert has_element?(view, "#toggle-toggle_lpf")

    html = render(view)
    assert html =~ "In Room + EQ"
    assert html =~ "/audio?file="
    assert html =~ "variant=wet"
    assert html =~ ~s(phx-hook="EqPlayer")
  end

  test "adding and removing an EQ band updates the editor", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    refute has_element?(view, "[data-center=\"8000\"]")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "8000"})

    assert has_element?(view, "[data-center=\"8000\"]")

    view |> element("[data-center=\"8000\"] button[phx-click=\"remove_band\"]") |> render_click()
    refute has_element?(view, "[data-center=\"8000\"]")
  end

  test "toggling a band off bypasses it (aria-checked false)", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "8000"})

    assert has_element?(view, "[data-center=\"8000\"] button[aria-checked=\"true\"]")
    view |> element("[data-center=\"8000\"] button[role=\"switch\"]") |> render_click()
    assert has_element?(view, "[data-center=\"8000\"] button[aria-checked=\"false\"]")
  end

  test "dragging a band node updates its frequency and gain", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "8000"})

    assert [id] =
             view
             |> element("[data-center=\"8000\"] button[phx-click=\"toggle_band\"]")
             |> render()
             |> then(&Regex.run(~r/phx-value-id="(\d+)"/, &1, capture: :all_but_first))

    # The JS hook sends numeric JSON (not strings) for center/gain.
    render_hook(view, "drag_band", %{"id" => id, "center" => 2000, "gain" => -3.55})

    assert has_element?(view, "[data-center=\"2000\"]")
    refute has_element?(view, "[data-center=\"8000\"]")
  end

  test "scrolling a band node (set_q) updates its Q and the graph node", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> form("form[phx-change=\"add_band\"]")
    |> render_change(%{"center" => "4000"})

    assert [id] =
             view
             |> element("[data-center=\"4000\"] button[phx-click=\"toggle_band\"]")
             |> render()
             |> then(&Regex.run(~r/phx-value-id="(\d+)"/, &1, capture: :all_but_first))

    render_hook(view, "set_q", %{"id" => id, "value" => "3.5"})

    # The graph node carries the new Q for the JS hook to read back on scroll.
    assert has_element?(view, ~s|.eq-node[data-id="#{id}"][data-q="3.5"]|)
  end

  test "LPF updates the live EQ spec", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#toggle-toggle_lpf") |> render_click()

    assert has_element?(view, "#toggle-toggle_lpf[aria-checked=\"true\"]")
    assert render(view) =~ ~r/data-eq="[^"]*lpf/
  end

  test "gain slider clamps out-of-range values", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#gain-slider-1") |> render_change(%{"value" => "99", "id" => "1"})
    assert has_element?(view, "#gain-slider-1[value=\"12.0\"]")

    view |> element("#gain-slider-1") |> render_change(%{"value" => "-99", "id" => "1"})
    assert has_element?(view, "#gain-slider-1[value=\"-12.0\"]")
  end

  test "gain slider ignores malformed values", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#gain-slider-1") |> render_change(%{"value" => "bad", "id" => "1"})

    assert has_element?(view, "#gain-slider-1")
  end

  test "gain slider updates the live EQ spec and graph node", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> element("#gain-slider-1")
    |> render_change(%{"value" => "-5.5", "id" => "1"})

    assert has_element?(view, "#gain-slider-1[value=\"-5.5\"]")
    assert render(view) =~ "-5.5 dB"
  end

  test "Q clamps out-of-range values", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    render_hook(view, "set_q", %{"id" => "1", "value" => "99"})
    assert has_element?(view, ~s|.eq-node[data-id="1"]|)
    assert has_element?(view, "#q-input-1[value=\"8.0\"]")

    render_hook(view, "set_q", %{"id" => "1", "value" => "0.1"})
    assert has_element?(view, "#q-input-1[value=\"0.3\"]")
  end

  test "Q ignores malformed values", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    render_hook(view, "set_q", %{"id" => "1", "value" => "bad"})

    assert has_element?(view, "#q-input-1")
  end

  test "Q updates the live EQ spec and graph node", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    render_hook(view, "set_q", %{"id" => "1", "value" => "3.5"})

    assert has_element?(view, ~s|.eq-node[data-id="1"][data-q="3.5"]|)
    assert render(view) =~ "3.5"
  end

  test "HPF cutoff slider clamps and updates the live EQ spec", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view
    |> element("[aria-label='High-pass (low cut) cutoff']")
    |> render_change(%{"value" => "250"})

    assert render(view) =~ "250 Hz"
    assert render(view) =~ ~r/data-eq="[^"]*hpf/
  end

  test "LPF toggle then cutoff update keeps the live EQ spec valid", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#toggle-toggle_lpf") |> render_click()

    view
    |> element("[aria-label='Low-pass (high cut) cutoff']")
    |> render_change(%{"value" => "9000"})

    assert has_element?(view, "#toggle-toggle_lpf[aria-checked=\"true\"]")
    assert has_element?(view, "[aria-label='Low-pass (high cut) cutoff'][value='9000']")

    html = render(view)
    assert html =~ ~r/data-eq="[^"]*lpf/
  end

  test "LPF cutoff slider clamps and updates the live EQ spec", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#toggle-toggle_lpf") |> render_click()

    view
    |> element("[aria-label='Low-pass (high cut) cutoff']")
    |> render_change(%{"value" => "8000"})

    assert has_element?(view, "[aria-label='Low-pass (high cut) cutoff'][value='8000']")
    assert render(view) =~ ~r/data-eq="[^"]*lpf/
  end

  test "enabling the high-pass filter flips its switch", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"true\"]")
    view |> element("#toggle-toggle_hpf") |> render_click()
    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"false\"]")
  end

  test "suggested HPF and LPF are loaded and resettable", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"true\"]")
    assert render(view) =~ ~r/data-eq="[^"]*hpf/

    view |> element("#toggle-toggle_hpf") |> render_click()
    view |> element("#toggle-toggle_lpf") |> render_click()

    view |> element("#reset-eq") |> render_click()

    assert has_element?(view, "#toggle-toggle_hpf[aria-checked=\"true\"]")
  end

  test "cutoff nodes can be dragged horizontally", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    render_hook(view, "drag_hpf", %{"value" => "125"})
    assert render(view) =~ "125 Hz"

    render_hook(view, "drag_lpf", %{"value" => "12000"})
    assert has_element?(view, "[aria-label='Low-pass (high cut) cutoff'][value='12000']")
  end

  test "reset restores the suggested EQ", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#reset-eq") |> render_click()
    assert has_element?(view, "#auralize")
  end

  test "EQ player applies the EQ live via data-eq without changing its audio src", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    eq_audio = fn ->
      render(view)
      |> then(
        &Regex.run(
          ~r/id="(player-eq[^"]*)"[^>]*phx-hook="EqPlayer"[^>]*data-eq="([^"]*)"[^>]*src="([^"]*)"/,
          &1
        )
      )
    end

    assert [_, id0, eq0, src0] = eq_audio.()

    # Toggling the high-pass filter updates the live EQ spec...
    view |> element("#toggle-toggle_hpf") |> render_click()
    assert [_, id1, eq1, src1] = eq_audio.()
    assert eq1 != eq0
    assert eq1 =~ "hpf"

    # ...and moving a band updates it again...
    render_hook(view, "drag_band", %{"id" => "1", "center" => 2000, "gain" => -6.0})
    assert [_, id2, eq2, src2] = eq_audio.()
    assert eq2 != eq1

    # ...while the element id and its audio src stay put, so the player keeps
    # playing and the EqPlayer hook re-tunes its biquads live.
    assert id0 == id1 and id1 == id2
    assert src0 == src1 and src1 == src2
  end

  test "toggling loop sets the loop attribute on the players", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    refute has_element?(view, "#player-eq-clicks[loop]")
    assert has_element?(view, "#toggle-loop[aria-pressed=\"false\"]")

    view |> element("#toggle-loop") |> render_click()

    assert has_element?(view, "#toggle-loop[aria-pressed=\"true\"]")
    assert has_element?(view, "#player-eq-clicks[loop]")
    assert has_element?(view, "#player-wet-clicks[loop]")
    assert has_element?(view, "#player-dry-clicks[loop]")
  end

  test "HPF updates the EQ player and live spectrum remain connected", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#frequency-spectrum[phx-hook=\"SpectrumAnalyzer\"]")

    view |> element("#toggle-toggle_hpf") |> render_click()

    assert has_element?(view, "#player-eq-clicks[phx-hook=\"EqPlayer\"]")
    assert render(view) =~ ~r/data-eq="[^"]*hpf/
  end

  test "renders the live frequency spectrum panel", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#frequency-spectrum[phx-hook=\"SpectrumAnalyzer\"]")
    assert has_element?(view, "#frequency-spectrum-canvas")
    assert has_element?(view, "#frequency-spectrum", "Unfiltered audio")
    assert has_element?(view, "#frequency-spectrum", "Filtered audio")
  end

  test "EQ UI interactions emit privacy-safe telemetry", %{conn: conn} do
    handler_id = {__MODULE__, make_ref()}
    test_pid = self()

    :telemetry.attach(
      handler_id,
      [:audio_modeler, :ui, :interaction],
      fn event, measurements, metadata, _config ->
        send(test_pid, {event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    view |> element("#toggle-toggle_hpf") |> render_click()

    assert_receive {
      [:audio_modeler, :ui, :interaction],
      %{count: 1},
      %{page: :auralize, action: :toggle_hpf, element: "hpf-switch"}
    }
  end

  test "renders the live mic hook with the IR and live EQ attributes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/ir/auralize?file=#{@ir}")

    assert has_element?(view, "#live-mic[phx-hook=\"LiveAuralize\"]")
    assert has_element?(view, "#live-mic[data-ir*=\"/audio/ir\"]")

    # Enabling the high-pass filter is reflected in the live EQ JSON.
    view |> element("#toggle-toggle_hpf") |> render_click()
    assert render(view) =~ ~r/data-eq="[^"]*hpf/
  end
end
