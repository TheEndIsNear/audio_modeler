defmodule AudioModelerWeb.IRLive do
  @moduledoc """
  Interactive acoustic analysis for a single impulse-response file.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.IR

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Room Analyzer")
      |> assign(:files, IR.list())
      |> allow_upload(:ir,
        accept: ~w(.wav),
        max_entries: 1,
        max_file_size: 300_000_000
      )

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    files = socket.assigns.files
    default = files |> List.first() |> then(&(&1 && &1.name))
    selected = Map.get(params, "file", default)

    {:noreply, socket |> assign(:selected, selected) |> load_profile(selected)}
  end

  @impl true
  def handle_event("select", %{"name" => name}, socket) do
    AudioModeler.UITelemetry.event(:overview, :select_ir, %{element: "ir-select"})
    {:noreply, push_patch(socket, to: ir_path("/ir", name))}
  end

  def handle_event("validate_ir", _params, socket) do
    AudioModeler.UITelemetry.event(:overview, :validate_ir_upload, %{element: "ir-upload"})
    {:noreply, socket}
  end

  def handle_event("cancel_ir", %{"ref" => ref}, socket) do
    AudioModeler.UITelemetry.event(:overview, :cancel_ir_upload, %{element: "ir-upload-cancel"})
    {:noreply, cancel_upload(socket, :ir, ref)}
  end

  def handle_event("upload_ir", _params, socket) do
    AudioModeler.UITelemetry.event(:overview, :upload_ir, %{element: "ir-upload-submit"})

    results =
      consume_uploaded_entries(socket, :ir, fn %{path: path}, entry ->
        {:ok, IR.import_file(path, entry.client_name)}
      end)

    socket =
      case results do
        [{:ok, name}] ->
          socket
          |> assign(:files, IR.list())
          |> put_flash(:info, "Imported #{name}.")
          |> push_patch(to: ir_path("/ir", name))

        [{:error, reason}] ->
          put_flash(socket, :error, "Could not import file: #{inspect(reason)}")

        _ ->
          socket
      end

    {:noreply, socket}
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
        <div class="mb-3">
          <h1 class="text-2xl font-bold tracking-tight">Room Acoustic Analyzer</h1>
          <p class="text-sm opacity-70 mt-1">
            Inspect the acoustic character of a room from its impulse response.
          </p>
        </div>

        <.tabs active={:overview} selected={@selected} />

        <div class="grid grid-cols-1 lg:grid-cols-[15rem_1fr] gap-4">
          <div class="space-y-4">
            <.file_sidebar files={@files} selected={@selected} />
            <.ir_uploader uploads={@uploads} />
          </div>

          <section>
            <div :if={@error} class="rounded-lg bg-error/10 text-error px-4 py-3 text-sm">
              Could not analyze file: {@error}
            </div>

            <div :if={@profile} id="profile" class="space-y-3">
              <.metadata profile={@profile} />
              <.metric_grid profile={@profile} />
              <.ir_player file={@selected} />
              <.chart_card title="Impulse Response" subtitle="amplitude over time">
                {Phoenix.HTML.raw(waveform_svg(@profile.waveform))}
              </.chart_card>
              <.chart_card title="Energy Decay Curve" subtitle="Schroeder integration (dB)">
                {Phoenix.HTML.raw(edc_svg(@profile.edc))}
              </.chart_card>
              <.interpretation notes={@profile.interpretation} />

              <.link
                navigate={ir_path("/ir/frequency", @selected)}
                class="inline-flex items-center gap-1 text-sm font-medium text-primary hover:underline"
              >
                View frequency analysis & EQ suggestions <span aria-hidden="true">&rarr;</span>
              </.link>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :uploads, :map, required: true

  defp ir_uploader(assigns) do
    ~H"""
    <form
      id="ir-upload-form"
      phx-submit="upload_ir"
      phx-change="validate_ir"
      class="rounded-xl border border-base-300 bg-base-100 p-3"
    >
      <h2 class="text-xs font-semibold uppercase tracking-wide opacity-60 mb-2">
        Add a room
      </h2>

      <label
        phx-drop-target={@uploads.ir.ref}
        class="flex flex-col items-center justify-center gap-1 rounded-lg border border-dashed border-base-300 px-3 py-4 text-center cursor-pointer hover:bg-base-200 transition-colors"
      >
        <.icon name="hero-arrow-up-tray" class="size-5 opacity-60" />
        <span class="text-xs opacity-70">Drop a WAV impulse response or click to browse</span>
        <.live_file_input upload={@uploads.ir} class="sr-only" />
      </label>

      <div :for={entry <- @uploads.ir.entries} class="mt-3 text-xs">
        <div class="flex items-center justify-between gap-2">
          <span class="truncate">{entry.client_name}</span>
          <button
            type="button"
            phx-click="cancel_ir"
            phx-value-ref={entry.ref}
            class="opacity-50 hover:opacity-100"
            aria-label="Cancel upload"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </div>
        <div class="mt-1 h-1.5 w-full rounded-full bg-base-200 overflow-hidden">
          <div class="h-full bg-primary transition-all" style={"width: #{entry.progress}%"} />
        </div>
        <p :for={err <- upload_errors(@uploads.ir, entry)} class="mt-1 text-error">
          {upload_error_label(err)}
        </p>
      </div>

      <p :for={err <- upload_errors(@uploads.ir)} class="mt-2 text-xs text-error">
        {upload_error_label(err)}
      </p>

      <button
        :if={@uploads.ir.entries != []}
        type="submit"
        class="mt-3 w-full rounded-lg bg-primary px-3 py-1.5 text-sm font-medium text-primary-content hover:opacity-90"
      >
        Import
      </button>
    </form>
    """
  end

  defp upload_error_label(:too_large), do: "File is too large."
  defp upload_error_label(:not_accepted), do: "Only .wav files are accepted."
  defp upload_error_label(:too_many_files), do: "Only one file at a time."
  defp upload_error_label(other), do: to_string(other)

  attr :file, :string, required: true

  defp ir_player(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-3">
      <div class="flex items-center gap-2 mb-1">
        <.icon name="hero-speaker-wave" class="size-4 opacity-60" />
        <h3 class="text-sm font-semibold">Listen to the impulse response</h3>
      </div>
      <p class="text-xs opacity-60 mb-3">
        The raw room response (mono) — usually a sharp crack or sweep followed by the room's decay tail.
      </p>
      <audio
        id={"ir-audio-#{slug(@file)}"}
        controls
        preload="none"
        src={~p"/audio/ir?file=#{@file}"}
        class="w-full"
      />
    </div>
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
    <div class="space-y-5">
      <div>
        <div class="flex items-center gap-2 mb-2">
          <h3 class="text-sm font-semibold">Reverberation</h3>
          <span class="text-xs opacity-50">how long the room sustains sound</span>
        </div>
        <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <.metric_card
            param="EDT"
            value={reverb_value(@profile.reverb.edt)}
            unit="s"
            reliable={@profile.reverb.edt.reliable?}
            descriptor={reverb_descriptor(@profile.reverb.edt)}
          />
          <.metric_card
            param="T20"
            value={reverb_value(@profile.reverb.t20)}
            unit="s"
            reliable={@profile.reverb.t20.reliable?}
            descriptor={reverb_descriptor(@profile.reverb.t20)}
          />
          <.metric_card
            param="T30"
            value={reverb_value(@profile.reverb.t30)}
            unit="s"
            reliable={@profile.reverb.t30.reliable?}
            descriptor={reverb_descriptor(@profile.reverb.t30)}
          />
        </div>
      </div>

      <div>
        <div class="flex items-center gap-2 mb-2">
          <h3 class="text-sm font-semibold">Level &amp; Dynamics</h3>
          <span class="text-xs opacity-50">peak, loudness, DC, and clipping</span>
        </div>
        <div class="grid grid-cols-2 sm:grid-cols-4 gap-3">
          <.metric_card
            param="RMS"
            value={format_number(@profile.levels.rms_dbfs, 1)}
            unit="dBFS"
            descriptor="Average programme level."
          />
          <.metric_card
            param="Sample peak"
            value={format_number(@profile.levels.peak_dbfs, 1)}
            unit="dBFS"
            descriptor="Highest absolute sample."
          />
          <.metric_card
            param="True peak"
            value={format_number(@profile.levels.true_peak_dbfs, 1)}
            unit="dBTP"
            descriptor="Estimated inter-sample peak."
          />
          <.metric_card
            param="Crest"
            value={format_number(@profile.levels.crest_db, 1)}
            unit="dB"
            descriptor="Peak-to-RMS dynamic range."
          />
          <.metric_card
            param="DC offset"
            value={format_number(@profile.levels.dc_offset, 4)}
            unit=""
            descriptor={dc_descriptor(@profile.levels.dc_offset)}
          />
          <.metric_card
            param="Clipped"
            value={format_number(@profile.levels.clipping_ratio * 100, 3)}
            unit="%"
            descriptor={"#{@profile.levels.clipped_samples} samples"}
          />
        </div>
      </div>

      <div>
        <div class="flex items-center gap-2 mb-2">
          <h3 class="text-sm font-semibold">Spectrum &amp; Stereo</h3>
          <span class="text-xs opacity-50">tone shape and channel relationship</span>
        </div>
        <div class="grid grid-cols-2 sm:grid-cols-4 gap-3">
          <.metric_card
            param="Centroid"
            value={format_number(@profile.spectrum.centroid_hz, 0)}
            unit="Hz"
            descriptor="Spectral brightness center."
          />
          <.metric_card
            param="Spectral tilt"
            value={format_number(@profile.spectrum.tilt_db_per_octave, 2)}
            unit="dB/oct"
            descriptor="Overall high-frequency slope."
          />
          <.metric_card
            param="Flatness"
            value={format_number(@profile.spectrum.flatness, 3)}
            unit=""
            descriptor="0 tonal, 1 noise-like."
          />
          <.metric_card
            param="Phase correlation"
            value={format_number(@profile.stereo.phase_correlation, 3)}
            unit=""
            descriptor={phase_descriptor(@profile.stereo.phase_correlation)}
          />
          <.metric_card
            param="Stereo width"
            value={format_number(@profile.stereo.width, 2)}
            unit=""
            descriptor="Side-to-mid energy ratio."
          />
          <.metric_card
            param="Mid / Side"
            value={"#{format_number(@profile.stereo.mid_db, 1)} / #{format_number(@profile.stereo.side_db, 1)}"}
            unit="dB"
            descriptor="Relative mid and side levels."
          />
        </div>
      </div>

      <div>
        <div class="flex items-center gap-2 mb-2">
          <h3 class="text-sm font-semibold">Clarity &amp; Definition</h3>
          <span class="text-xs opacity-50">how clear and direct the sound is</span>
        </div>
        <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <.metric_card
            param="C50"
            value={format_number(@profile.clarity.c50, 1)}
            unit="dB"
            descriptor={clarity_descriptor(@profile.clarity.c50, :speech)}
          />
          <.metric_card
            param="C80"
            value={format_number(@profile.clarity.c80, 1)}
            unit="dB"
            descriptor={clarity_descriptor(@profile.clarity.c80, :music)}
          />
          <.metric_card
            param="Ts"
            value={format_number(@profile.clarity.ts * 1000, 1)}
            unit="ms"
            descriptor={"Definition (D50) #{format_number(@profile.clarity.d50 * 100, 0)}% of energy in first 50 ms."}
          />
        </div>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :inner_block, required: true

  defp chart_card(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-3">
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
    <div class="rounded-xl border border-base-300 bg-base-100 p-3">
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

  defp reverb_descriptor(%{seconds: nil}), do: "Not enough decay range for a reliable fit."

  defp reverb_descriptor(%{seconds: s}) do
    cond do
      s < 0.3 -> "Very dry — a well-damped space."
      s < 0.6 -> "Short — good for speech."
      s < 1.2 -> "Moderate — a lively room."
      s < 2.0 -> "Long — reverberant, hall-like."
      true -> "Very long — strongly echoic."
    end
  end

  defp clarity_descriptor(c, :speech) do
    cond do
      c >= 2.0 -> "Clear, intelligible speech."
      c >= -2.0 -> "Balanced speech clarity."
      true -> "Muddy — speech may be hard to follow."
    end
  end

  defp clarity_descriptor(c, :music) do
    cond do
      c >= 4.0 -> "Very defined, articulate music."
      c >= 0.0 -> "Well-balanced music clarity."
      true -> "Washed-out, blended music."
    end
  end

  defp dc_descriptor(offset) do
    cond do
      abs(offset) < 0.001 -> "No meaningful DC offset."
      abs(offset) < 0.01 -> "Small DC offset."
      true -> "Significant DC offset — check polarity or filtering."
    end
  end

  defp phase_descriptor(correlation) do
    cond do
      correlation >= 0.8 -> "Coherent mono-compatible image."
      correlation >= 0.3 -> "Moderately correlated stereo."
      correlation >= -0.3 -> "Broad or weakly correlated stereo."
      true -> "Possible phase cancellation risk."
    end
  end

  defp format_number(nil, _), do: "–"

  defp format_number(value, decimals) do
    :erlang.float_to_binary(value * 1.0, decimals: decimals)
  end

  defp fnum(value), do: :erlang.float_to_binary(value * 1.0, decimals: 1)

  defp channel_label(1), do: "mono"
  defp channel_label(2), do: "stereo"
  defp channel_label(n), do: "#{n} ch"
end
