defmodule AudioModelerWeb.IRLive do
  @moduledoc """
  Interactive acoustic analysis for a single impulse-response file.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.IR

  @impl true
  def mount(_params, _session, socket) do
    files = IR.list()
    selected = files |> List.first() |> then(&(&1 && &1.name))

    socket =
      socket
      |> assign(:page_title, "Room Analyzer")
      |> assign(:files, files)
      |> assign(:selected, selected)
      |> load_profile(selected)

    {:ok, socket}
  end

  @impl true
  def handle_event("select", %{"name" => name}, socket) do
    {:noreply, socket |> assign(:selected, name) |> load_profile(name)}
  end

  defp load_profile(socket, nil), do: assign(socket, profile: nil, error: nil)

  defp load_profile(socket, name) do
    case IR.analyze(name) do
      {:ok, profile} -> assign(socket, profile: profile, error: nil)
      {:error, reason} -> assign(socket, profile: nil, error: inspect(reason))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-5xl">
        <div class="mb-8">
          <h1 class="text-2xl font-bold tracking-tight">Room Acoustic Analyzer</h1>
          <p class="text-sm opacity-70 mt-1">
            Inspect the acoustic character of a room from its impulse response.
          </p>
        </div>

        <div class="grid grid-cols-1 lg:grid-cols-[18rem_1fr] gap-6">
          <aside>
            <h2 class="text-xs font-semibold uppercase tracking-wide opacity-60 mb-2">
              Impulse Responses
            </h2>
            <ul id="ir-list" class="space-y-1">
              <li :for={file <- @files}>
                <button
                  id={"ir-#{file.name}"}
                  phx-click="select"
                  phx-value-name={file.name}
                  class={[
                    "w-full text-left px-3 py-2 rounded-lg text-sm transition-colors",
                    if(@selected == file.name,
                      do: "bg-primary text-primary-content",
                      else: "hover:bg-base-200"
                    )
                  ]}
                >
                  {file.name}
                </button>
              </li>
              <li :if={@files == []} class="text-sm opacity-60 px-3 py-2">
                No IR files found. Run <code phx-no-curly-interpolation>mix ir.fetch_sample</code>.
              </li>
            </ul>
          </aside>

          <section>
            <div :if={@error} class="rounded-lg bg-error/10 text-error px-4 py-3 text-sm">
              Could not analyze file: {@error}
            </div>

            <div :if={@profile} id="profile" class="space-y-6">
              <.metadata profile={@profile} />
              <.metric_grid profile={@profile} />
              <.chart_card title="Impulse Response" subtitle="amplitude over time">
                {Phoenix.HTML.raw(waveform_svg(@profile.waveform))}
              </.chart_card>
              <.chart_card title="Energy Decay Curve" subtitle="Schroeder integration (dB)">
                {Phoenix.HTML.raw(edc_svg(@profile.edc))}
              </.chart_card>
              <.interpretation notes={@profile.interpretation} />
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :profile, :map, required: true

  defp metadata(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-x-6 gap-y-1 text-sm opacity-80">
      <span class="font-semibold opacity-100">{@profile.name}</span>
      <span>{@profile.sample_rate} Hz</span>
      <span>{@profile.bits_per_sample}-bit</span>
      <span>{channel_label(@profile.channels)}</span>
      <span>{format_number(@profile.duration_ms, 0)} ms</span>
    </div>
    """
  end

  attr :profile, :map, required: true

  defp metric_grid(assigns) do
    ~H"""
    <div class="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-6 gap-3">
      <.metric
        label="EDT"
        value={reverb_value(@profile.reverb.edt)}
        unit="s"
        reliable={@profile.reverb.edt.reliable?}
      />
      <.metric
        label="T20"
        value={reverb_value(@profile.reverb.t20)}
        unit="s"
        reliable={@profile.reverb.t20.reliable?}
      />
      <.metric
        label="T30"
        value={reverb_value(@profile.reverb.t30)}
        unit="s"
        reliable={@profile.reverb.t30.reliable?}
      />
      <.metric label="C50" value={format_number(@profile.clarity.c50, 1)} unit="dB" />
      <.metric label="C80" value={format_number(@profile.clarity.c80, 1)} unit="dB" />
      <.metric label="Ts" value={format_number(@profile.clarity.ts * 1000, 1)} unit="ms" />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :unit, :string, default: ""
  attr :reliable, :boolean, default: nil

  defp metric(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 px-4 py-3">
      <div class="flex items-center justify-between">
        <span class="text-xs font-semibold uppercase tracking-wide opacity-60">{@label}</span>
        <span
          :if={@reliable == false}
          title="Low confidence fit"
          class="text-[10px] px-1.5 py-0.5 rounded bg-warning/20 text-warning"
        >
          low
        </span>
      </div>
      <div class="mt-1 text-xl font-semibold tabular-nums">
        {@value}<span class="text-xs font-normal opacity-50 ml-1">{@unit}</span>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :inner_block, required: true

  defp chart_card(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <div class="mb-3">
        <h3 class="text-sm font-semibold">{@title}</h3>
        <p :if={@subtitle} class="text-xs opacity-50">{@subtitle}</p>
      </div>
      <div class="w-full overflow-hidden">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  attr :notes, :list, required: true

  defp interpretation(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <h3 class="text-sm font-semibold mb-2">Interpretation</h3>
      <ul class="space-y-1 text-sm opacity-80 list-disc list-inside">
        <li :for={note <- @notes}>{note}</li>
      </ul>
    </div>
    """
  end

  # ---- SVG chart rendering ------------------------------------------------

  @width 920
  @height 200

  defp waveform_svg(points) do
    max_amp =
      points
      |> Enum.map(&abs(&1.v))
      |> Enum.max(fn -> 1.0 end)
      |> max(1.0e-6)

    mid = @height / 2
    n = max(length(points), 1)

    path =
      points
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {%{v: v}, i} ->
        x = i / (n - 1) * @width
        y = mid - v / max_amp * (mid - 6)
        cmd = if i == 0, do: "M", else: "L"
        "#{cmd}#{fnum(x)},#{fnum(y)}"
      end)

    """
    <svg viewBox="0 0 #{@width} #{@height}" class="w-full h-auto" preserveAspectRatio="none">
      <line x1="0" y1="#{mid}" x2="#{@width}" y2="#{mid}" stroke="currentColor" stroke-opacity="0.15" />
      <path d="#{path}" fill="none" stroke="var(--color-primary, #570df8)" stroke-width="1.2" />
    </svg>
    """
  end

  defp edc_svg(points) do
    floor_db = -60.0

    path =
      points
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {%{v: v}, i} ->
        n = max(length(points), 1)
        x = i / (n - 1) * @width
        clamped = v |> min(0.0) |> max(floor_db)
        y = clamped / floor_db * (@height - 10) + 5
        cmd = if i == 0, do: "M", else: "L"
        "#{cmd}#{fnum(x)},#{fnum(y)}"
      end)

    grid =
      [-10, -20, -30, -40, -50]
      |> Enum.map_join("", fn db ->
        y = db / floor_db * (@height - 10) + 5

        """
        <line x1="0" y1="#{fnum(y)}" x2="#{@width}" y2="#{fnum(y)}" stroke="currentColor" stroke-opacity="0.08" />
        <text x="4" y="#{fnum(y - 2)}" font-size="9" fill="currentColor" fill-opacity="0.4">#{db} dB</text>
        """
      end)

    """
    <svg viewBox="0 0 #{@width} #{@height}" class="w-full h-auto" preserveAspectRatio="none">
      #{grid}
      <path d="#{path}" fill="none" stroke="var(--color-primary, #570df8)" stroke-width="1.5" />
    </svg>
    """
  end

  # ---- formatting helpers -------------------------------------------------

  defp reverb_value(%{seconds: nil}), do: "–"
  defp reverb_value(%{seconds: s}), do: format_number(s, 2)

  defp format_number(nil, _), do: "–"

  defp format_number(value, decimals) do
    :erlang.float_to_binary(value * 1.0, decimals: decimals)
  end

  defp fnum(value), do: :erlang.float_to_binary(value * 1.0, decimals: 1)

  defp channel_label(1), do: "mono"
  defp channel_label(2), do: "stereo"
  defp channel_label(n), do: "#{n} ch"
end
