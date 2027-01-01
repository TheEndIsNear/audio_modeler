defmodule AudioModelerWeb.IRAuralizeLive do
  @moduledoc """
  Auralization: hear a dry source played in the selected room, with and without
  EQ. The EQ starts from the suggested correction and can be customized live.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.Auralize
  alias AudioModeler.Auralize.Source
  alias AudioModeler.IR

  @eq_frequencies [
    31,
    40,
    50,
    63,
    80,
    100,
    125,
    160,
    200,
    250,
    315,
    400,
    500,
    630,
    800,
    1000,
    1250,
    1600,
    2000,
    2500,
    3150,
    4000,
    5000,
    6300,
    8000,
    10_000,
    12_500,
    16_000,
    20_000
  ]

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Auralize")
      |> assign(:files, IR.list())
      |> assign(:sources, Source.all())
      |> assign(:source, "clicks")
      |> assign(:frequencies, @eq_frequencies)
      |> assign(:eq_bands, [])
      |> assign(:suggested, [])
      |> assign(:suggested_hpf, %AudioModeler.Filter.Cut{on: false, freq: 80.0})
      |> assign(:suggested_lpf, %AudioModeler.Filter.Cut{on: false, freq: 16_000.0})
      |> assign(:band_seq, 0)
      |> assign(:hpf, %AudioModeler.Filter.Cut{on: false, freq: 80.0})
      |> assign(:lpf, %AudioModeler.Filter.Cut{on: false, freq: 16_000.0})
      |> assign(:eq_summary, nil)
      |> assign(:rendering, false)
      |> assign(:rendering_key, nil)
      |> assign(:loop, false)
      |> allow_upload(:source,
        accept: ~w(.wav),
        max_entries: 1,
        max_file_size: 100_000_000
      )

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
    AudioModeler.UITelemetry.event(:auralize, :select_ir, %{element: "ir-select"})
    {:noreply, push_patch(socket, to: ir_path("/ir/auralize", name))}
  end

  def handle_event("source", %{"id" => id}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :select_source, %{element: "source-select"})
    socket = if Source.valid?(id), do: assign(socket, :source, id), else: socket
    {:noreply, warm(socket)}
  end

  def handle_event("validate_source", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :validate_source_upload, %{element: "source-upload"})

    {:noreply, socket}
  end

  def handle_event("cancel_source", %{"ref" => ref}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :cancel_source_upload, %{
      element: "source-upload-cancel"
    })

    {:noreply, cancel_upload(socket, :source, ref)}
  end

  def handle_event("upload_source", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :upload_source, %{element: "source-upload-submit"})

    results =
      consume_uploaded_entries(socket, :source, fn %{path: path}, entry ->
        {:ok, Source.import_file(path, entry.client_name)}
      end)

    socket =
      case results do
        [{:ok, id}] ->
          socket
          |> assign(:sources, Source.all())
          |> assign(:source, id)
          |> put_flash(:info, "Imported dry source.")
          |> warm()

        [{:error, reason}] ->
          put_flash(socket, :error, "Could not import audio: #{inspect(reason)}")

        _ ->
          socket
      end

    {:noreply, socket}
  end

  def handle_event("set_gain", %{"id" => id, "value" => v}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :set_gain, %{element: "eq-gain-slider", band_id: id})

    case Float.parse(v) do
      {gain, _} -> {:noreply, update_band(socket, to_int(id), :gain_db, gain, -12.0, 12.0)}
      :error -> {:noreply, socket}
    end
  end

  def handle_event("set_q", %{"id" => id, "value" => v}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :set_q, %{element: "eq-q-input", band_id: id})

    case Float.parse(v) do
      {q, _} -> {:noreply, update_band(socket, to_int(id), :q, q, 0.3, 8.0)}
      :error -> {:noreply, socket}
    end
  end

  # Live drag of a band node on the graph: vertical sets gain, horizontal the
  # center frequency.
  def handle_event("drag_band", %{"id" => id, "gain" => g, "center" => c}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :drag_band, %{element: "eq-graph-band", band_id: id})

    id = to_int(id)

    bands =
      Enum.map(socket.assigns.eq_bands, fn
        %AudioModeler.Filter.Band{} = band when band.id == id ->
          %AudioModeler.Filter.Band{
            band
            | gain_db: clamp(to_float(g), -12.0, 12.0),
              center: round(clamp(to_float(c), 20.0, 20_000.0))
          }

        %AudioModeler.Filter.Band{} = band ->
          band
      end)

    {:noreply, assign(socket, :eq_bands, bands)}
  end

  def handle_event("toggle_band", %{"id" => id}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :toggle_band, %{
      element: "eq-band-switch",
      band_id: id
    })

    id = to_int(id)

    bands =
      Enum.map(socket.assigns.eq_bands, fn
        %AudioModeler.Filter.Band{} = band when band.id == id ->
          %AudioModeler.Filter.Band{band | on: not band.on}

        %AudioModeler.Filter.Band{} = band ->
          band
      end)

    {:noreply, assign(socket, :eq_bands, bands)}
  end

  def handle_event("remove_band", %{"id" => id}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :remove_band, %{
      element: "eq-remove-band",
      band_id: id
    })

    id = to_int(id)
    bands = Enum.reject(socket.assigns.eq_bands, &(&1.id == id))
    {:noreply, assign(socket, :eq_bands, bands)}
  end

  def handle_event("add_band", %{"center" => ""}, socket), do: {:noreply, socket}

  def handle_event("add_band", %{"center" => c}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :add_band, %{element: "eq-add-band"})
    center = to_int(c)
    id = socket.assigns.band_seq + 1

    bands =
      if Enum.any?(socket.assigns.eq_bands, &(&1.center == center)) do
        socket.assigns.eq_bands
      else
        [
          %AudioModeler.Filter.Band{id: id, center: center, gain_db: -3.0, q: 1.4, on: true}
          | socket.assigns.eq_bands
        ]
        |> Enum.sort_by(& &1.center)
      end

    {:noreply, assign(socket, eq_bands: bands, band_seq: id)}
  end

  def handle_event("reset_eq", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :reset_eq, %{element: "eq-reset"})

    {:noreply,
     socket
     |> assign(:eq_bands, socket.assigns.suggested)
     |> assign(:hpf, socket.assigns.suggested_hpf)
     |> assign(:lpf, socket.assigns.suggested_lpf)}
  end

  def handle_event("drag_hpf", %{"value" => value}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :drag_hpf, %{element: "eq-hpf-marker"})
    freq = to_float(value) |> clamp(20.0, 2000.0)

    {:noreply,
     update(socket, :hpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | freq: freq}
     end)}
  end

  def handle_event("drag_lpf", %{"value" => value}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :drag_lpf, %{element: "eq-lpf-marker"})
    freq = to_float(value) |> clamp(500.0, 20_000.0)

    {:noreply,
     update(socket, :lpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | freq: freq}
     end)}
  end

  def handle_event("toggle_hpf", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :toggle_hpf, %{element: "hpf-switch"})

    {:noreply,
     update(socket, :hpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | on: not cut.on}
     end)}
  end

  def handle_event("toggle_lpf", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :toggle_lpf, %{element: "lpf-switch"})

    {:noreply,
     update(socket, :lpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | on: not cut.on}
     end)}
  end

  def handle_event("toggle_loop", _params, socket) do
    AudioModeler.UITelemetry.event(:auralize, :toggle_loop, %{element: "audio-loop"})
    {:noreply, update(socket, :loop, &(not &1))}
  end

  def handle_event("set_hpf", %{"value" => v}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :set_hpf, %{element: "hpf-slider"})

    {:noreply,
     update(socket, :hpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | freq: clamp(to_float(v), 20.0, 2000.0)}
     end)}
  end

  def handle_event("set_lpf", %{"value" => v}, socket) do
    AudioModeler.UITelemetry.event(:auralize, :set_lpf, %{element: "lpf-slider"})

    {:noreply,
     update(socket, :lpf, fn %AudioModeler.Filter.Cut{} = cut ->
       %AudioModeler.Filter.Cut{cut | freq: clamp(to_float(v), 500.0, 20_000.0)}
     end)}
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

  defp load_eq(socket, nil) do
    assign(socket,
      eq_bands: [],
      suggested: [],
      suggested_hpf: %AudioModeler.Filter.Cut{on: false, freq: 80.0},
      suggested_lpf: %AudioModeler.Filter.Cut{on: false, freq: 16_000.0},
      hpf: %AudioModeler.Filter.Cut{on: false, freq: 80.0},
      lpf: %AudioModeler.Filter.Cut{on: false, freq: 16_000.0},
      band_seq: 0,
      eq_summary: nil,
      error: nil
    )
  end

  defp load_eq(socket, name) do
    case IR.eq(name) do
      {:ok, eq} ->
        bands =
          eq.bands
          |> Enum.with_index(1)
          |> Enum.map(fn {b, i} ->
            %AudioModeler.Filter.Band{
              id: i,
              center: b.center,
              gain_db: b.gain_db,
              q: b.q,
              reason: b.reason,
              on: true
            }
          end)

        assign(socket,
          eq_bands: bands,
          suggested: bands,
          suggested_hpf: eq.hpf,
          suggested_lpf: eq.lpf,
          hpf: eq.hpf,
          lpf: eq.lpf,
          band_seq: length(bands),
          eq_summary: eq.summary,
          error: nil
        )

      {:error, reason} ->
        assign(socket,
          eq_bands: [],
          suggested: [],
          suggested_hpf: %AudioModeler.Filter.Cut{on: false, freq: 80.0},
          suggested_lpf: %AudioModeler.Filter.Cut{on: false, freq: 16_000.0},
          hpf: %AudioModeler.Filter.Cut{on: false, freq: 80.0},
          lpf: %AudioModeler.Filter.Cut{on: false, freq: 16_000.0},
          band_seq: 0,
          eq_summary: nil,
          error: inspect(reason)
        )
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

  defp update_band(socket, id, field, value, lo, hi) do
    bands =
      Enum.map(socket.assigns.eq_bands, fn
        %AudioModeler.Filter.Band{} = band when band.id == id ->
          value = clamp(value, lo, hi)

          case field do
            :gain_db -> %AudioModeler.Filter.Band{band | gain_db: value}
            :q -> %AudioModeler.Filter.Band{band | q: value}
          end

        %AudioModeler.Filter.Band{} = band ->
          band
      end)

    assign(socket, :eq_bands, bands)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-7xl">
        <div class="mb-3">
          <h1 class="text-2xl font-bold tracking-tight">Auralize</h1>
          <p class="text-sm opacity-70 mt-1">
            Hear a dry source played in this room — then tune the EQ and hear the difference.
          </p>
        </div>

        <.tabs active={:auralize} selected={@selected} />

        <div class="grid grid-cols-1 lg:grid-cols-[15rem_1fr] gap-4">
          <.file_sidebar files={@files} selected={@selected} />

          <section>
            <div :if={@error} class="rounded-lg bg-error/10 text-error px-4 py-3 text-sm">
              Could not prepare audio: {@error}
            </div>

            <div :if={@selected} id="auralize" class="space-y-3">
              <.source_picker sources={@sources} source={@source} uploads={@uploads} />

              <%= if @rendering do %>
                <.rendering_state />
              <% else %>
                <div class="flex items-center justify-end">
                  <button
                    id="toggle-loop"
                    type="button"
                    phx-click="toggle_loop"
                    aria-pressed={to_string(@loop)}
                    class={[
                      "inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-medium transition-colors",
                      @loop && "bg-primary text-primary-content",
                      !@loop && "bg-base-200 text-base-content/70 hover:bg-base-300"
                    ]}
                  >
                    <.icon name="hero-arrow-path" class="size-3.5" />
                    Loop {if @loop, do: "on", else: "off"}
                  </button>
                </div>
                <div class="grid grid-cols-1 md:grid-cols-3 gap-4">
                  <.player
                    title="Dry"
                    subtitle="no room"
                    accent="base"
                    src={audio_src(@selected, @source, "dry", [])}
                    key={"dry-#{@source}"}
                    loop={@loop}
                  />
                  <.player
                    title="In Room"
                    subtitle="source ⊛ impulse response"
                    accent="primary"
                    src={audio_src(@selected, @source, "wet", [])}
                    key={"wet-#{@source}"}
                    loop={@loop}
                  />
                  <.player
                    title="In Room + EQ"
                    subtitle="your EQ — adjust it live while playing"
                    accent="success"
                    src={audio_src(@selected, @source, "wet", [])}
                    key={"eq-#{@source}"}
                    hook="EqPlayer"
                    loop={@loop}
                    data_eq={live_spec_json(@eq_bands, @hpf, @lpf)}
                  />
                </div>

                <.spectrum_analyzer />
              <% end %>

              <.filter_strip hpf={@hpf} lpf={@lpf} />

              <.eq_editor
                eq_bands={@eq_bands}
                hpf={@hpf}
                lpf={@lpf}
                summary={@eq_summary}
                frequencies={@frequencies}
              />

              <.live_mic file={@selected} spec_json={live_spec_json(@eq_bands, @hpf, @lpf)} />

              <p class="text-[11px] opacity-50 leading-snug">
                The in-room sound is rendered on the server by convolving the dry source with the
                impulse response. On “In Room + EQ” the EQ runs live in your browser, so you can
                play the clip and tune the EQ, HPF and LPF while it keeps playing. Use Loop to
                repeat it hands-free.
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

  attr :file, :string, required: true
  attr :spec_json, :string, required: true

  defp live_mic(assigns) do
    ~H"""
    <div
      id="live-mic"
      phx-hook="LiveAuralize"
      data-ir={~p"/audio/ir?file=#{@file}"}
      data-eq={@spec_json}
      class="rounded-xl border border-base-300 bg-base-100 p-4"
    >
      <div class="flex items-center gap-2 mb-1">
        <.icon name="hero-microphone" class="size-4 opacity-60" />
        <h3 class="text-sm font-semibold">Live input (microphone)</h3>
      </div>
      <p class="text-xs opacity-60 mb-3">
        Speak or play into your mic and hear it in this room in real time, with your EQ applied
        before the room. All processing runs in your browser.
      </p>

      <div class="flex flex-wrap items-center gap-3">
        <button
          type="button"
          data-role="start"
          class="rounded-lg bg-primary px-3 py-1.5 text-sm font-medium text-primary-content hover:opacity-90"
        >
          Start mic
        </button>
        <button
          type="button"
          data-role="stop"
          class="hidden rounded-lg border border-base-300 px-3 py-1.5 text-sm hover:bg-base-200"
        >
          Stop
        </button>

        <label class="flex items-center gap-2 text-xs opacity-70">
          Output
          <input type="range" data-role="gain" min="0" max="1.5" step="0.01" value="1" class="w-28" />
        </label>

        <span data-role="status" class="text-xs opacity-60">idle</span>
      </div>

      <div class="mt-3 flex items-start gap-2 rounded-lg bg-warning/10 text-warning px-3 py-2 text-xs">
        <.icon name="hero-exclamation-triangle" class="size-4 mt-0.5 shrink-0" />
        <span>
          Use headphones. Routing the processed mic to your speakers will feed back and howl.
        </span>
      </div>
    </div>
    """
  end

  attr :sources, :list, required: true
  attr :source, :string, required: true
  attr :uploads, :map, required: true

  defp source_picker(assigns) do
    ~H"""
    <div>
      <h3 class="text-sm font-semibold mb-2">Dry source</h3>
      <div class="flex flex-wrap gap-2">
        <button
          :for={s <- @sources}
          id={"source-#{slug(s.id)}"}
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

        <form
          id="source-upload-form"
          phx-submit="upload_source"
          phx-change="validate_source"
          class="flex items-center"
        >
          <label
            phx-drop-target={@uploads.source.ref}
            class="flex items-center gap-2 px-3 py-2 rounded-lg border border-dashed border-base-300 cursor-pointer hover:bg-base-200 transition-colors"
            title="Upload a WAV to play through the room"
          >
            <.icon name="hero-arrow-up-tray" class="size-4 opacity-60" />
            <span class="text-xs opacity-70">Upload audio</span>
            <.live_file_input upload={@uploads.source} class="sr-only" />
          </label>

          <div :for={entry <- @uploads.source.entries} class="ml-2 flex items-center gap-2">
            <button
              type="submit"
              class="text-xs rounded-lg bg-primary px-2.5 py-1.5 font-medium text-primary-content hover:opacity-90"
            >
              Import “{entry.client_name}”
            </button>
            <button
              type="button"
              phx-click="cancel_source"
              phx-value-ref={entry.ref}
              class="opacity-50 hover:opacity-100"
              aria-label="Cancel upload"
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>
        </form>
      </div>

      <p :for={err <- upload_errors(@uploads.source)} class="mt-2 text-xs text-error">
        {source_upload_error(err)}
      </p>
    </div>
    """
  end

  defp source_upload_error(:too_large), do: "File is too large."
  defp source_upload_error(:not_accepted), do: "Only .wav files are accepted."
  defp source_upload_error(:too_many_files), do: "Only one file at a time."
  defp source_upload_error(other), do: to_string(other)

  defp spectrum_analyzer(assigns) do
    ~H"""
    <div
      id="frequency-spectrum"
      phx-hook="SpectrumAnalyzer"
      class="rounded-xl border border-base-300 bg-base-100 p-3"
    >
      <div class="mb-3 flex items-start justify-between gap-4">
        <div>
          <h3 class="text-sm font-semibold">Live Frequency Spectrum</h3>
          <p class="mt-0.5 text-[11px] opacity-50">
            Unfiltered and filtered playback spectra compared with the active EQ response.
          </p>
        </div>
        <span class="rounded-full bg-base-200 px-2 py-1 text-[10px] font-medium opacity-70">
          20 Hz–20 kHz
        </span>
      </div>
      <canvas
        id="frequency-spectrum-canvas"
        class="block h-[220px] w-full rounded-lg bg-slate-950 ring-1 ring-slate-800"
        aria-label="Live frequency spectrum and EQ response"
      ></canvas>
      <div class="mt-2 flex flex-wrap gap-4 text-[11px] opacity-60">
        <span class="inline-flex items-center gap-1.5">
          <span class="h-0.5 w-4 bg-sky-400"></span> Unfiltered audio
        </span>
        <span class="inline-flex items-center gap-1.5">
          <span class="h-0.5 w-4 bg-orange-400"></span> Filtered audio
        </span>
        <span class="inline-flex items-center gap-1.5">
          <span class="h-0.5 w-4 bg-green-400"></span> EQ transfer response
        </span>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, required: true
  attr :accent, :string, required: true
  attr :src, :string, required: true
  attr :key, :string, required: true
  attr :hook, :string, default: nil
  attr :loop, :boolean, default: false
  attr :data_eq, :string, default: nil

  defp player(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-3 flex flex-col gap-2">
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
        id={"player-#{@key}"}
        phx-hook={@hook}
        data-eq={@data_eq}
        controls
        loop={@loop}
        preload="none"
        class="w-full"
        src={@src}
      ></audio>
    </div>
    """
  end

  attr :hpf, :map, required: true
  attr :lpf, :map, required: true

  defp filter_strip(assigns) do
    ~H"""
    <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
      <.cut_filter
        label="High-pass (low cut)"
        hint="rolls off below the cutoff"
        toggle="toggle_hpf"
        change="set_hpf"
        filter={@hpf}
        min={20}
        max={2000}
        step={1}
      />
      <.cut_filter
        label="Low-pass (high cut)"
        hint="rolls off above the cutoff"
        toggle="toggle_lpf"
        change="set_lpf"
        filter={@lpf}
        min={500}
        max={20_000}
        step={100}
      />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :hint, :string, required: true
  attr :toggle, :string, required: true
  attr :change, :string, required: true
  attr :filter, :map, required: true
  attr :min, :integer, required: true
  attr :max, :integer, required: true
  attr :step, :integer, required: true

  defp cut_filter(assigns) do
    ~H"""
    <div class={[
      "rounded-xl border p-3 transition-colors",
      if(@filter.on, do: "border-primary/50 bg-primary/5", else: "border-base-300 bg-base-100")
    ]}>
      <div class="flex items-center justify-between mb-2">
        <div>
          <h3 class="text-sm font-semibold">{@label}</h3>
          <p class="text-[11px] opacity-50">{@hint}</p>
        </div>
        <button
          id={"toggle-#{@toggle}"}
          phx-click={@toggle}
          role="switch"
          aria-checked={to_string(@filter.on)}
          class={[
            "relative h-6 w-11 rounded-full transition-colors",
            if(@filter.on, do: "bg-primary", else: "bg-base-300")
          ]}
        >
          <span class={[
            "absolute top-0.5 size-5 rounded-full bg-base-100 shadow transition-all",
            if(@filter.on, do: "left-[1.375rem]", else: "left-0.5")
          ]} />
        </button>
      </div>

      <div class={["flex items-center gap-3", not @filter.on && "opacity-40"]}>
        <input
          type="range"
          min={@min}
          max={@max}
          step={@step}
          value={round(@filter.freq)}
          phx-change={@change}
          phx-debounce="80"
          disabled={not @filter.on}
          name="value"
          class="w-full"
          aria-label={"#{@label} cutoff"}
        />
        <span class="w-16 text-right text-sm font-semibold tabular-nums">
          {format_hz(round(@filter.freq))}
        </span>
      </div>
    </div>
    """
  end

  attr :eq_bands, :list, required: true
  attr :hpf, :map, required: true
  attr :lpf, :map, required: true
  attr :summary, :string, default: nil
  attr :frequencies, :list, required: true

  defp eq_editor(assigns) do
    available = assigns.frequencies -- Enum.map(assigns.eq_bands, & &1.center)
    spec = current_spec(assigns.eq_bands, assigns.hpf, assigns.lpf)

    assigns =
      assigns
      |> assign(:available, available)
      |> assign(:spec, spec)
      |> assign(:geo, eq_geometry())

    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-3">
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

      <div
        id="eq-graph"
        phx-hook="EqGraph"
        data-w={@geo.w}
        data-h={@geo.h}
        data-padl={@geo.padl}
        data-padb={@geo.padb}
        data-range={@geo.range}
        class="w-full overflow-hidden mb-2 rounded-xl bg-slate-950 ring-1 ring-slate-800 p-2 select-none touch-none"
      >
        {Phoenix.HTML.raw(eq_curve_svg(@spec))}
      </div>
      <p class="text-[11px] opacity-50 mb-4">
        Drag a node to set frequency &amp; gain · scroll over a node to change Q (width).
      </p>

      <div :if={@eq_bands == []} class="text-sm opacity-60 mb-3">
        No EQ bands — add one below.
      </div>

      <div class="space-y-3">
        <div
          :for={band <- @eq_bands}
          id={"band-#{band.id}"}
          data-center={band.center}
          class={[
            "grid grid-cols-[2.5rem_3.5rem_1fr_5rem_2rem] items-center gap-3",
            not band.on && "opacity-45"
          ]}
        >
          <button
            id={"toggle-band-#{band.id}"}
            phx-click="toggle_band"
            phx-value-id={band.id}
            role="switch"
            aria-checked={to_string(band.on)}
            title={if(band.on, do: "Band on", else: "Band bypassed")}
            class={[
              "relative h-5 w-9 rounded-full transition-colors",
              if(band.on, do: "bg-success", else: "bg-base-300")
            ]}
          >
            <span class={[
              "absolute top-0.5 size-4 rounded-full bg-base-100 shadow transition-all",
              if(band.on, do: "left-[1.125rem]", else: "left-0.5")
            ]} />
          </button>

          <span class="text-sm font-semibold tabular-nums">{format_hz(band.center)}</span>

          <div class="flex items-center gap-2">
            <input
              id={"gain-slider-#{band.id}"}
              type="range"
              min="-12"
              max="12"
              step="0.5"
              value={band.gain_db}
              phx-change="set_gain"
              phx-value-id={band.id}
              phx-debounce="80"
              disabled={not band.on}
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
              id={"q-input-#{band.id}"}
              type="number"
              min="0.3"
              max="8"
              step="0.1"
              value={band.q}
              phx-change="set_q"
              phx-value-id={band.id}
              phx-debounce="80"
              name="value"
              class="w-14 rounded border border-base-300 bg-base-100 px-1.5 py-1 text-xs"
              aria-label={"#{band.center} Hz Q"}
            />
          </label>

          <button
            phx-click="remove_band"
            phx-value-id={band.id}
            class="justify-self-center text-base-content/40 hover:text-error"
            aria-label={"Remove #{band.center} Hz band"}
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>
      </div>

      <form
        :if={@available != []}
        id="add-band-form"
        phx-change="add_band"
        class="mt-4 flex items-center gap-2"
      >
        <label class="text-[11px] opacity-50">Add band</label>
        <select
          name="center"
          class="rounded-lg border border-base-300 bg-base-100 px-2 py-1 text-xs"
        >
          <option value="">Choose frequency…</option>
          <option :for={center <- @available} value={center}>{format_hz(center)} Hz</option>
        </select>
      </form>
    </div>
    """
  end

  # ---- EQ curve SVG -------------------------------------------------------

  @eq_w 960
  @eq_h 320
  @eq_pad_l 34
  @eq_pad_b 20
  @eq_range 15.0
  @band_colors ~w(#f97316 #eab308 #22c55e #06b6d4 #3b82f6 #a855f7 #ec4899 #f43f5e)

  defp eq_geometry,
    do: %{w: @eq_w, h: @eq_h, padl: @eq_pad_l, padb: @eq_pad_b, range: @eq_range}

  defp eq_curve_svg(spec) do
    f_min = :math.log10(20)
    f_max = :math.log10(20_000)
    plot_w = @eq_w - @eq_pad_l
    plot_h = @eq_h - @eq_pad_b
    mid = plot_h / 2

    x_of = fn freq -> @eq_pad_l + (:math.log10(freq) - f_min) / (f_max - f_min) * plot_w end
    y_of = fn gain -> mid - gain / @eq_range * (mid - 12) end

    coeffs = AudioModeler.Biquad.spec_coefficients(spec)

    # Enabled bands, colored by center order, for individual curves + nodes.
    colored_bands =
      spec.bands
      |> Enum.filter(& &1.on)
      |> Enum.sort_by(& &1.center)
      |> Enum.with_index()
      |> Enum.map(fn {b, i} -> {b, Enum.at(@band_colors, rem(i, length(@band_colors)))} end)

    gridlines =
      [12, 6, 0, -6, -12]
      |> Enum.map_join("", fn db ->
        y = y_of.(db)
        weight = if db == 0, do: "0.35", else: "0.12"

        "<line x1=\"#{@eq_pad_l}\" y1=\"#{fnum(y)}\" x2=\"#{@eq_w}\" y2=\"#{fnum(y)}\" stroke=\"#64748b\" stroke-opacity=\"#{weight}\" />" <>
          "<text x=\"#{@eq_pad_l - 6}\" y=\"#{fnum(y + 3)}\" text-anchor=\"end\" font-size=\"10\" fill=\"#94a3b8\" fill-opacity=\"0.7\">#{if(db > 0, do: "+")}#{db}</text>"
      end)

    freq_grid =
      [31, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000]
      |> Enum.map_join("", fn f ->
        x = x_of.(f)

        "<line x1=\"#{fnum(x)}\" y1=\"0\" x2=\"#{fnum(x)}\" y2=\"#{fnum(plot_h)}\" stroke=\"#64748b\" stroke-opacity=\"0.1\" />" <>
          "<text x=\"#{fnum(x)}\" y=\"#{@eq_h - 6}\" text-anchor=\"middle\" font-size=\"10\" fill=\"#94a3b8\" fill-opacity=\"0.7\">#{format_hz(f)}</text>"
      end)

    samples = 0..300

    curve_point = fn cs, i ->
      lf = f_min + (f_max - f_min) * i / 300
      freq = :math.pow(10, lf)
      {x_of.(freq), y_of.(AudioModeler.Biquad.magnitude_db(cs, freq))}
    end

    line_path =
      samples
      |> Enum.map_join(" ", fn i ->
        {x, y} = curve_point.(coeffs, i)
        cmd = if i == 0, do: "M", else: "L"
        "#{cmd}#{fnum(x)},#{fnum(y)}"
      end)

    {x0, _} = curve_point.(coeffs, 0)
    {xn, _} = curve_point.(coeffs, 300)

    fill_path =
      "M#{fnum(x0)},#{fnum(mid)} " <>
        Enum.map_join(samples, " ", fn i ->
          {x, y} = curve_point.(coeffs, i)
          "L#{fnum(x)},#{fnum(y)}"
        end) <> " L#{fnum(xn)},#{fnum(mid)} Z"

    band_curves =
      Enum.map_join(colored_bands, "", fn {b, color} ->
        cs = [
          AudioModeler.Biquad.peaking(b.gain_db, b.center, b.q, AudioModeler.Biquad.default_fs())
        ]

        d =
          Enum.map_join(samples, " ", fn i ->
            {x, y} = curve_point.(cs, i)
            cmd = if i == 0, do: "M", else: "L"
            "#{cmd}#{fnum(x)},#{fnum(y)}"
          end)

        "<path d=\"#{d}\" fill=\"none\" stroke=\"#{color}\" stroke-opacity=\"0.4\" stroke-width=\"1\" />"
      end)

    cutoff_nodes =
      [{spec.hpf, "HPF", "hpf"}, {spec.lpf, "LPF", "lpf"}]
      |> Enum.reject(fn {freq, _label, _kind} -> is_nil(freq) end)
      |> Enum.map_join("", fn {freq, label, kind} ->
        x = x_of.(freq)

        "<g class=\"cutoff-node\" data-kind=\"#{kind}\" data-frequency=\"#{freq}\" style=\"cursor:ew-resize\">" <>
          "<rect x=\"#{fnum(x - 8)}\" y=\"0\" width=\"16\" height=\"#{fnum(plot_h)}\" fill=\"transparent\" />" <>
          "<line x1=\"#{fnum(x)}\" y1=\"0\" x2=\"#{fnum(x)}\" y2=\"#{fnum(plot_h)}\" stroke=\"#38bdf8\" stroke-width=\"2\" stroke-opacity=\"0.9\" />" <>
          "<circle cx=\"#{fnum(x)}\" cy=\"#{fnum(mid)}\" r=\"7\" fill=\"#38bdf8\" fill-opacity=\"0.2\" stroke=\"#38bdf8\" stroke-width=\"2\" />" <>
          "<text x=\"#{fnum(x + 4)}\" y=\"16\" font-size=\"10\" font-weight=\"700\" fill=\"#38bdf8\">#{label}</text>" <>
          "</g>"
      end)

    nodes =
      Enum.map_join(colored_bands, "", fn {b, color} ->
        x = x_of.(b.center)
        y = y_of.(b.gain_db)

        ~s(<g class="eq-node" data-id="#{b.id}" data-q="#{fnum(b.q)}" style="cursor:grab">) <>
          ~s(<circle cx="#{fnum(x)}" cy="#{fnum(y)}" r="16" fill="transparent" />) <>
          ~s(<circle cx="#{fnum(x)}" cy="#{fnum(y)}" r="7" fill="#{color}" fill-opacity="0.25" stroke="#{color}" stroke-width="2" />) <>
          ~s(<circle cx="#{fnum(x)}" cy="#{fnum(y)}" r="2" fill="#{color}" />) <>
          ~s(<text x="#{fnum(x)}" y="#{fnum(y - 12)}" text-anchor="middle" font-size="10" font-weight="600" fill="#{color}">#{format_hz(b.center)}</text>) <>
          ~s(</g>)
      end)

    cut_markers =
      [{spec.hpf, "HPF"}, {spec.lpf, "LPF"}]
      |> Enum.reject(fn {f, _} -> is_nil(f) end)
      |> Enum.map_join("", fn {f, label} ->
        x = x_of.(f)

        "<line x1=\"#{fnum(x)}\" y1=\"0\" x2=\"#{fnum(x)}\" y2=\"#{fnum(plot_h)}\" stroke=\"#38bdf8\" stroke-opacity=\"0.5\" stroke-dasharray=\"4 3\" />" <>
          "<text x=\"#{fnum(x)}\" y=\"12\" text-anchor=\"middle\" font-size=\"9\" font-weight=\"600\" fill=\"#38bdf8\">#{label}</text>"
      end)

    """
    <svg viewBox="0 0 #{@eq_w} #{@eq_h}" class="w-full h-auto" preserveAspectRatio="xMidYMid meet" font-family="ui-sans-serif, system-ui, sans-serif">
      <defs>
        <linearGradient id="eq-fill" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="#22c55e" stop-opacity="0.35" />
          <stop offset="100%" stop-color="#22c55e" stop-opacity="0.02" />
        </linearGradient>
      </defs>
      #{gridlines}
      #{freq_grid}
      #{cut_markers}
      <path d="#{fill_path}" fill="url(#eq-fill)" stroke="none" />
      #{band_curves}
      <path d="#{line_path}" fill="none" stroke="#4ade80" stroke-width="2.5" stroke-linejoin="round" />
      #{cutoff_nodes}
      #{nodes}
    </svg>
    """
  end

  # ---- helpers ------------------------------------------------------------

  defp current_spec(eq_bands, hpf, lpf) do
    %AudioModeler.Filter.Spec{
      bands: eq_bands,
      hpf: if(hpf.on, do: hpf.freq),
      lpf: if(lpf.on, do: lpf.freq)
    }
  end

  # Compact JSON of the active EQ for the browser's Web Audio graph: only
  # enabled bands, no bypassed ones, with the on/off field dropped.
  defp live_spec_json(eq_bands, hpf, lpf) do
    bands =
      eq_bands
      |> Enum.filter(& &1.on)
      |> Enum.map(&%{center: &1.center, gain_db: &1.gain_db, q: &1.q})

    Jason.encode!(%{
      bands: bands,
      hpf: if(hpf.on, do: hpf.freq),
      lpf: if(lpf.on, do: lpf.freq)
    })
  end

  defp audio_src(file, source, variant, _eq_bands) do
    "/audio?file=#{URI.encode_www_form(file)}&source=#{URI.encode_www_form(source)}&variant=#{variant}"
  end

  defp format_hz(hz) when hz >= 1000, do: "#{Float.round(hz / 1000, 1)}k"
  defp format_hz(hz), do: "#{round(hz)}"

  defp format_gain(gain) do
    rounded = Float.round(gain * 1.0, 1)
    prefix = if rounded > 0, do: "+", else: ""
    "#{prefix}#{:erlang.float_to_binary(rounded, decimals: 1)}"
  end

  defp fnum(value), do: :erlang.float_to_binary(value * 1.0, decimals: 1)

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  defp to_int(i) when is_integer(i), do: i
  defp to_int(f) when is_float(f), do: round(f)
  defp to_int(s) when is_binary(s), do: String.to_integer(s)

  defp to_float(n) when is_number(n), do: n * 1.0

  defp to_float(s) when is_binary(s) do
    case Float.parse(s) do
      {f, _} -> f
      :error -> 0.0
    end
  end
end
