defmodule AudioModelerWeb.IRAuralizeLive do
  @moduledoc """
  Auralization: hear a dry source played in the selected room, with and without
  the suggested corrective EQ.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.Auralize.Synth
  alias AudioModeler.IR

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Auralize")
      |> assign(:files, IR.list())
      |> assign(:sources, Synth.sources())
      |> assign(:source, "clicks")

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    files = socket.assigns.files
    default = files |> List.first() |> then(&(&1 && &1.name))
    selected = Map.get(params, "file", default)

    {:noreply, socket |> assign(:selected, selected) |> load_eq(selected)}
  end

  @impl true
  def handle_event("select", %{"name" => name}, socket) do
    {:noreply, push_patch(socket, to: ir_path("/ir/auralize", name))}
  end

  def handle_event("source", %{"id" => id}, socket) do
    socket = if Synth.valid?(id), do: assign(socket, :source, id), else: socket
    {:noreply, socket}
  end

  defp load_eq(socket, nil), do: assign(socket, eq: nil, error: nil)

  defp load_eq(socket, name) do
    case IR.eq(name) do
      {:ok, eq} -> assign(socket, eq: eq, error: nil)
      {:error, reason} -> assign(socket, eq: nil, error: inspect(reason))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-5xl">
        <div class="mb-6">
          <h1 class="text-2xl font-bold tracking-tight">Auralize</h1>
          <p class="text-sm opacity-70 mt-1">
            Hear a dry source played in this room — then hear it again with the suggested EQ.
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

              <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                <.player
                  title="Dry"
                  subtitle="no room"
                  accent="base"
                  file={@selected}
                  source={@source}
                  variant="dry"
                />
                <.player
                  title="In Room"
                  subtitle="source ⊛ impulse response"
                  accent="primary"
                  file={@selected}
                  source={@source}
                  variant="wet"
                />
                <.player
                  title="In Room + EQ"
                  subtitle="EQ applied before the room"
                  accent="success"
                  file={@selected}
                  source={@source}
                  variant="eq"
                />
              </div>

              <p class="text-[11px] opacity-50 leading-snug">
                Audio is rendered on the server by convolving the dry source with the impulse
                response. The first play of a room may take a moment while it renders. The EQ
                variant applies the cuts below to the source before it enters the room.
              </p>

              <.eq_applied eq={@eq} />
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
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
  attr :file, :string, required: true
  attr :source, :string, required: true
  attr :variant, :string, required: true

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
      <audio
        id={"player-#{@variant}-#{slug(@file)}-#{@source}"}
        controls
        preload="none"
        class="w-full"
        src={audio_src(@file, @source, @variant)}
      ></audio>
    </div>
    """
  end

  attr :eq, :map, default: nil

  defp eq_applied(assigns) do
    ~H"""
    <div :if={@eq} class="rounded-xl border border-base-300 bg-base-100 p-4">
      <h3 class="text-sm font-semibold mb-1">EQ applied in the “+ EQ” variant</h3>
      <p class="text-xs opacity-60 mb-3">{@eq.summary}</p>

      <div :if={@eq.bands == []} class="text-sm opacity-60">
        No cuts suggested for this room — the “+ EQ” variant matches “In Room”.
      </div>

      <ul :if={@eq.bands != []} class="flex flex-wrap gap-2">
        <li
          :for={band <- @eq.bands}
          class="text-xs tabular-nums rounded-lg border border-base-200 px-2.5 py-1.5"
        >
          <span class="font-semibold">{format_hz(band.center)}</span>
          <span class="text-error ml-1">{band.gain_db} dB</span>
          <span class="opacity-50 ml-1">Q{band.q}</span>
        </li>
      </ul>
    </div>
    """
  end

  defp audio_src(file, source, variant) do
    "/audio?file=#{URI.encode_www_form(file)}&source=#{URI.encode_www_form(source)}&variant=#{variant}"
  end

  defp format_hz(hz) when hz >= 1000, do: "#{Float.round(hz / 1000, 1)}k"
  defp format_hz(hz), do: "#{round(hz)}"
end
