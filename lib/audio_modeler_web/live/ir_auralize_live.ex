defmodule AudioModelerWeb.IRAuralizeLive do
  @moduledoc """
  Auralization: hear a dry source played in the selected room, with and without
  EQ. The EQ starts from the suggested correction and can be customized live.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.Auralize
  alias AudioModeler.Auralize.Synth
  alias AudioModeler.IR

  @octaves [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000]

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Auralize")
      |> assign(:files, IR.list())
      |> assign(:sources, Synth.sources())
      |> assign(:source, "clicks")
      |> assign(:octaves, @octaves)
      |> assign(:eq_bands, [])
      |> assign(:suggested, [])
      |> assign(:eq_summary, nil)
      |> assign(:rendering, false)
      |> assign(:rendering_key, nil)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    files = socket.assigns.files
    default = files |> List.first() |> then(&(&1 && &1.name))
    selected = Map.get(params, "file", default)

    {:noreply,
     socket
     |> assign(:selected, selected)
     |> load_eq(selected)
     |> warm()}
  end

  @impl true
  def handle_event("select", %{"name" => name}, socket) do
    {:noreply, push_patch(socket, to: ir_path("/ir/auralize", name))}
  end

  def handle_event("source", %{"id" => id}, socket) do
    socket = if Synth.valid?(id), do: assign(socket, :source, id), else: socket
    {:noreply, warm(socket)}
  end

  def handle_event("set_gain", %{"center" => c, "value" => v}, socket) do
    {:noreply, update_band(socket, to_int(c), :gain_db, to_float(v), -12.0, 12.0)}
  end

  def handle_event("set_q", %{"center" => c, "value" => v}, socket) do
    {:noreply, update_band(socket, to_int(c), :q, to_float(v), 0.3, 8.0)}
  end

  def handle_event("remove_band", %{"center" => c}, socket) do
    center = to_int(c)
    bands = Enum.reject(socket.assigns.eq_bands, &(&1.center == center))
    {:noreply, assign(socket, :eq_bands, bands)}
  end

  def handle_event("add_band", %{"center" => c}, socket) do
    center = to_int(c)

    bands =
      if Enum.any?(socket.assigns.eq_bands, &(&1.center == center)) do
        socket.assigns.eq_bands
      else
        [%{center: center, gain_db: -3.0, q: 1.4} | socket.assigns.eq_bands]
        |> Enum.sort_by(& &1.center)
      end

    {:noreply, assign(socket, :eq_bands, bands)}
  end

  def handle_event("reset_eq", _params, socket) do
    {:noreply, assign(socket, :eq_bands, socket.assigns.suggested)}
  end

  @impl true
  def handle_async(:warm, {:ok, key}, socket) do
    socket =
      if socket.assigns.rendering_key == key do
        assign(socket, rendering: false)
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_async(:warm, {:exit, _reason}, socket) do
    {:noreply, assign(socket, rendering: false)}
  end

  defp load_eq(socket, nil),
    do: assign(socket, eq_bands: [], suggested: [], eq_summary: nil, error: nil)

  defp load_eq(socket, name) do
    case IR.eq(name) do
      {:ok, eq} ->
        assign(socket,
          eq_bands: eq.bands,
          suggested: eq.bands,
          eq_summary: eq.summary,
          error: nil
        )

      {:error, reason} ->
        assign(socket, eq_bands: [], suggested: [], eq_summary: nil, error: inspect(reason))
    end
  end

  defp warm(%{assigns: %{selected: nil}} = socket), do: assign(socket, rendering: false)

  defp warm(%{assigns: %{selected: file, source: source}} = socket) do
    if Auralize.cached?(file, source) do
      assign(socket, rendering: false)
    else
      key = {file, source}

      socket
      |> assign(rendering: true, rendering_key: key)
      |> start_async(:warm, fn ->
        Auralize.prepare(file, source)
        key
      end)
    end
  end

  defp update_band(socket, center, field, value, lo, hi) do
    bands =
      Enum.map(socket.assigns.eq_bands, fn band ->
        if band.center == center,
          do: Map.put(band, field, clamp(value, lo, hi)),
          else: band
      end)

    assign(socket, :eq_bands, bands)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-5xl">
        <div class="mb-6">
          <h1 class="text-2xl font-bold tracking-tight">Auralize</h1>
          <p class="text-sm opacity-70 mt-1">
            Hear a dry source played in this room — then tune the EQ and hear the difference.
          </p>
        </div>

        <.tabs active={:auralize} selected={@selected} />

        <div class="grid grid-cols-1 lg:grid-cols-[18rem_1fr] gap-6">
          <.file_sidebar files={@files} selected={@selected} />

          <section>
            <div :if={@error} class="rounded-lg bg-error/10 text-error px-4 py-3 text-sm">
              Could not prepare audio: {@error}
            </div>

            <div :if={@selected} id="auralize" class="space-y-6">
              <.source_picker sources={@sources} source={@source} />

              <%= if @rendering do %>
                <.rendering_state />
              <% else %>
                <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                  <.player
                    title="Dry"
                    subtitle="no room"
                    accent="base"
                    src={audio_src(@selected, @source, "dry", [])}
                    key={"dry-#{@source}"}
                  />
                  <.player
                    title="In Room"
                    subtitle="source ⊛ impulse response"
                    accent="primary"
                    src={audio_src(@selected, @source, "wet", [])}
                    key={"wet-#{@source}"}
                  />
                  <.player
                    title="In Room + EQ"
                    subtitle="your EQ, applied before the room"
                    accent="success"
                    src={audio_src(@selected, @source, "eq", @eq_bands)}
                    key={"eq-#{@source}-#{eq_key(@eq_bands)}"}
                  />
                </div>
              <% end %>

              <.eq_editor eq_bands={@eq_bands} summary={@eq_summary} octaves={@octaves} />

              <p class="text-[11px] opacity-50 leading-snug">
                Audio is rendered on the server by convolving the dry source with the impulse
                response; the EQ is applied to the source before it enters the room. Adjust the EQ,
                then press play on “In Room + EQ” to hear your settings.
              </p>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp rendering_state(assigns) do
    ~H"""
    <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
      <div
        :for={_ <- 1..3}
        class="rounded-xl border border-base-300 bg-base-100 p-4 h-28 flex items-center justify-center"
      >
        <div class="flex items-center gap-2 text-sm opacity-60">
          <.icon name="hero-arrow-path" class="size-4 animate-spin" /> Rendering…
        </div>
      </div>
    </div>
    """
  end

  attr :sources, :list, required: true
  attr :source, :string, required: true

  defp source_picker(assigns) do
    ~H"""
    <div>
      <h3 class="text-sm font-semibold mb-2">Dry source</h3>
      <div class="flex flex-wrap gap-2">
        <button
          :for={s <- @sources}
          id={"source-#{s.id}"}
          phx-click="source"
          phx-value-id={s.id}
          class={[
            "text-left px-3 py-2 rounded-lg border transition-colors",
            if(@source == s.id,
              do: "border-primary bg-primary/10",
              else: "border-base-300 hover:bg-base-200"
            )
          ]}
        >
          <div class="text-sm font-medium">{s.name}</div>
          <div class="text-[11px] opacity-60">{s.desc}</div>
        </button>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, required: true
  attr :accent, :string, required: true
  attr :src, :string, required: true
  attr :key, :string, required: true

  defp player(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4 flex flex-col gap-3">
      <div>
        <div class="flex items-center gap-2">
          <span class={[
            "size-2 rounded-full",
            @accent == "primary" && "bg-primary",
            @accent == "success" && "bg-success",
            @accent == "base" && "bg-base-content/40"
          ]} />
          <h3 class="text-sm font-semibold">{@title}</h3>
        </div>
        <p class="text-[11px] opacity-50 mt-0.5">{@subtitle}</p>
      </div>
      <audio id={"player-#{@key}"} controls preload="none" class="w-full" src={@src}></audio>
    </div>
    """
  end

  attr :eq_bands, :list, required: true
  attr :summary, :string, default: nil
  attr :octaves, :list, required: true

  defp eq_editor(assigns) do
    available = assigns.octaves -- Enum.map(assigns.eq_bands, & &1.center)
    assigns = assign(assigns, :available, available)

    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <div class="flex items-center justify-between mb-1">
        <h3 class="text-sm font-semibold">Custom EQ</h3>
        <button
          id="reset-eq"
          phx-click="reset_eq"
          class="text-xs opacity-60 hover:opacity-100 underline"
        >
          Reset to suggested
        </button>
      </div>
      <p :if={@summary} class="text-xs opacity-60 mb-3">{@summary}</p>

      <div class="w-full overflow-hidden mb-4">
        {Phoenix.HTML.raw(eq_curve_svg(@eq_bands))}
      </div>

      <div :if={@eq_bands == []} class="text-sm opacity-60 mb-3">
        No EQ bands — “In Room + EQ” currently matches “In Room”. Add a band below.
      </div>

      <div class="space-y-3">
        <div
          :for={band <- @eq_bands}
          id={"band-#{band.center}"}
          class="grid grid-cols-[4rem_1fr_5rem_2rem] items-center gap-3"
        >
          <span class="text-sm font-semibold tabular-nums">{format_hz(band.center)}</span>

          <div class="flex items-center gap-2">
            <input
              type="range"
              min="-12"
              max="12"
              step="0.5"
              value={band.gain_db}
              phx-change="set_gain"
              phx-value-center={band.center}
              phx-debounce="80"
              name="value"
              class="w-full"
              aria-label={"#{band.center} Hz gain"}
            />
            <span class={[
              "w-14 text-right text-xs tabular-nums",
              band.gain_db < 0 && "text-error",
              band.gain_db > 0 && "text-success"
            ]}>
              {format_gain(band.gain_db)} dB
            </span>
          </div>

          <label class="flex items-center gap-1 text-[11px] opacity-70">
            Q
            <input
              type="number"
              min="0.3"
              max="8"
              step="0.1"
              value={band.q}
              phx-change="set_q"
              phx-value-center={band.center}
              phx-debounce="300"
              name="value"
              class="w-14 rounded border border-base-300 bg-base-100 px-1.5 py-1 text-xs"
            />
          </label>

          <button
            phx-click="remove_band"
            phx-value-center={band.center}
            class="justify-self-center text-base-content/40 hover:text-error"
            aria-label={"Remove #{band.center} Hz band"}
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>
      </div>

      <div :if={@available != []} class="mt-4 flex flex-wrap items-center gap-2">
        <span class="text-[11px] opacity-50">Add band:</span>
        <button
          :for={center <- @available}
          phx-click="add_band"
          phx-value-center={center}
          class="text-xs tabular-nums rounded-full border border-base-300 px-2.5 py-1 hover:bg-base-200"
        >
          + {format_hz(center)}
        </button>
      </div>
    </div>
    """
  end

  # ---- EQ curve SVG -------------------------------------------------------

  @eq_w 920
  @eq_h 150

  defp eq_curve_svg(bands) do
    f_min = :math.log10(20)
    f_max = :math.log10(20_000)
    mid = @eq_h / 2

    path =
      0..200
      |> Enum.map_join(" ", fn i ->
        lf = f_min + (f_max - f_min) * i / 200
        freq = :math.pow(10, lf)
        gain = total_gain_at(bands, freq)
        x = i / 200 * @eq_w
        y = mid - gain / 12.0 * (mid - 8)
        cmd = if i == 0, do: "M", else: "L"
        "#{cmd}#{fnum(x)},#{fnum(y)}"
      end)

    markers =
      Enum.map_join(bands, "", fn b ->
        x = (:math.log10(b.center) - f_min) / (f_max - f_min) * @eq_w

        "<line x1=\"#{fnum(x)}\" y1=\"0\" x2=\"#{fnum(x)}\" y2=\"#{@eq_h}\" stroke=\"currentColor\" stroke-opacity=\"0.1\" />" <>
          "<text x=\"#{fnum(x + 3)}\" y=\"12\" font-size=\"9\" fill=\"currentColor\" fill-opacity=\"0.5\">#{format_hz(b.center)}</text>"
      end)

    """
    <svg viewBox="0 0 #{@eq_w} #{@eq_h}" class="w-full h-auto" preserveAspectRatio="none">
      <line x1="0" y1="#{mid}" x2="#{@eq_w}" y2="#{mid}" stroke="currentColor" stroke-opacity="0.2" stroke-dasharray="4 4" />
      #{markers}
      <path d="#{path}" fill="none" stroke="var(--color-success, #16a34a)" stroke-width="2" />
    </svg>
    """
  end

  defp total_gain_at(bands, freq) do
    Enum.reduce(bands, 0.0, fn b, acc ->
      ratio = :math.log(freq / b.center) / :math.log(2)
      bw = 1.0 / b.q
      response = :math.exp(-(ratio * ratio) / (2 * bw * bw))
      acc + b.gain_db * response
    end)
  end

  # ---- helpers ------------------------------------------------------------

  defp audio_src(file, source, "eq", eq_bands) do
    eq = URI.encode_www_form(Auralize.encode_eq(eq_bands))

    "/audio?file=#{URI.encode_www_form(file)}&source=#{URI.encode_www_form(source)}&variant=eq&eq=#{eq}"
  end

  defp audio_src(file, source, variant, _eq_bands) do
    "/audio?file=#{URI.encode_www_form(file)}&source=#{URI.encode_www_form(source)}&variant=#{variant}"
  end

  defp eq_key(eq_bands), do: :erlang.phash2(Auralize.encode_eq(eq_bands))

  defp format_hz(hz) when hz >= 1000, do: "#{Float.round(hz / 1000, 1)}k"
  defp format_hz(hz), do: "#{round(hz)}"

  defp format_gain(gain) do
    rounded = Float.round(gain * 1.0, 1)
    prefix = if rounded > 0, do: "+", else: ""
    "#{prefix}#{:erlang.float_to_binary(rounded, decimals: 1)}"
  end

  defp fnum(value), do: :erlang.float_to_binary(value * 1.0, decimals: 1)

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  defp to_int(s), do: String.to_integer(s)

  defp to_float(s) do
    case Float.parse(s) do
      {f, _} -> f
      :error -> 0.0
    end
  end
end
