defmodule AudioModelerWeb.IRFrequencyLive do
  @moduledoc """
  Frequency-domain view of an impulse response: per-octave reverberation,
  EQ recommendations for problem frequencies, and a time–frequency heatmap.
  """
  use AudioModelerWeb, :live_view

  alias AudioModeler.IR

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Frequency & EQ")
      |> assign(:files, IR.list())

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    files = socket.assigns.files
    default = files |> List.first() |> then(&(&1 && &1.name))
    selected = Map.get(params, "file", default)

    {:noreply, socket |> assign(:selected, selected) |> load(selected)}
  end

  @impl true
  def handle_event("select", %{"name" => name}, socket) do
    {:noreply, push_patch(socket, to: ir_path("/ir/frequency", name))}
  end

  defp load(socket, nil), do: assign(socket, analysis: nil, error: nil)

  defp load(socket, name) do
    case IR.analyze_frequency(name) do
      {:ok, analysis} -> assign(socket, analysis: analysis, error: nil)
      {:error, reason} -> assign(socket, analysis: nil, error: inspect(reason))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-5xl">
        <div class="mb-6">
          <h1 class="text-2xl font-bold tracking-tight">Frequency &amp; EQ</h1>
          <p class="text-sm opacity-70 mt-1">
            See which frequencies the room sustains and how to tame problem ranges.
          </p>
        </div>

        <.tabs active={:frequency} selected={@selected} />

        <div class="grid grid-cols-1 lg:grid-cols-[18rem_1fr] gap-6">
          <.file_sidebar files={@files} selected={@selected} />

          <section>
            <div :if={@error} class="rounded-lg bg-error/10 text-error px-4 py-3 text-sm">
              Could not analyze file: {@error}
            </div>

            <div :if={@analysis} id="frequency" class="space-y-6">
              <.band_chart bands={@analysis.bands} />
              <.eq_panel eq={@analysis.eq} />
              <.heatmap spectrogram={@analysis.spectrogram} nyquist={@analysis.nyquist} />

              <div class="flex items-center justify-between">
                <.link
                  navigate={ir_path("/ir", @selected)}
                  class="inline-flex items-center gap-1 text-sm font-medium text-primary hover:underline"
                >
                  <span aria-hidden="true">&larr;</span> Back to overview
                </.link>
                <.link
                  navigate={ir_path("/ir/auralize", @selected)}
                  class="inline-flex items-center gap-1 text-sm font-medium text-primary hover:underline"
                >
                  Hear it: auralize this room <span aria-hidden="true">&rarr;</span>
                </.link>
              </div>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ---- octave-band reverberation chart ------------------------------------

  attr :bands, :list, required: true

  defp band_chart(assigns) do
    max_rt =
      assigns.bands
      |> Enum.map(&(&1.rt60 || 0.0))
      |> Enum.max(fn -> 1.0 end)
      |> max(0.1)

    assigns = assign(assigns, :max_rt, max_rt)

    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <div class="flex items-center gap-2 mb-1">
        <h3 class="text-sm font-semibold">Reverberation by Frequency</h3>
        <.info_tooltip param="T20" />
      </div>
      <p class="text-xs opacity-50 mb-4">
        RT60 (from the T20 slope) per octave band. Taller bars sustain longer.
      </p>

      <div class="space-y-2">
        <div :for={band <- @bands} class="flex items-center gap-3">
          <span class="w-14 shrink-0 text-right text-xs tabular-nums opacity-70">
            {format_hz(band.center)}
          </span>
          <div class="flex-1 h-6 rounded bg-base-200 overflow-hidden relative">
            <div
              class={[
                "h-full rounded transition-[width] duration-500",
                if(band.reliable?, do: "bg-primary", else: "bg-primary/40")
              ]}
              style={"width: #{bar_width(band.rt60, @max_rt)}%"}
            >
            </div>
            <span class="absolute inset-y-0 left-2 flex items-center text-[11px] font-medium tabular-nums">
              {rt_label(band.rt60)}
              <span :if={not band.reliable?} class="ml-1 opacity-50">(low)</span>
            </span>
          </div>
          <span class="w-16 shrink-0 text-right text-[11px] tabular-nums opacity-50">
            {format_number(band.energy_db, 1)} dB
          </span>
        </div>
      </div>

      <p class="text-[11px] opacity-50 mt-3 leading-snug">
        Faded bars marked <span class="opacity-70">(low)</span>
        are low-confidence: the band's decay was too short or noisy above the noise floor for a
        reliable slope fit — common at low frequencies. The trend across bands is still meaningful
        even when an individual value isn't exact.
      </p>
    </div>
    """
  end

  # ---- EQ recommendations -------------------------------------------------

  attr :eq, :map, required: true

  defp eq_panel(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <h3 class="text-sm font-semibold mb-1">Suggested EQ</h3>
      <p class="text-xs opacity-60 mb-4">{@eq.summary}</p>

      <div :if={@eq.bands == []} class="text-sm opacity-60">
        No corrective cuts recommended — reverberation is reasonably even.
      </div>

      <div :if={@eq.bands != []} class="space-y-4">
        <.eq_curve bands={@eq.bands} />

        <ul class="space-y-2">
          <li
            :for={band <- @eq.bands}
            class="flex items-start gap-3 rounded-lg border border-base-200 px-3 py-2"
          >
            <div class="shrink-0 w-16 text-center">
              <div class="text-sm font-semibold tabular-nums">{format_hz(band.center)}</div>
              <div class="text-[11px] opacity-60 tabular-nums">Q {band.q}</div>
            </div>
            <div class="shrink-0 w-16 text-center">
              <div class="text-lg font-bold tabular-nums text-error">{band.gain_db}</div>
              <div class="text-[11px] opacity-60">dB</div>
            </div>
            <p class="text-xs opacity-75 leading-snug pt-0.5">{band.reason}</p>
          </li>
        </ul>

        <p class="text-[11px] opacity-50 italic">
          Gentle starting-point cuts measured from the room's average decay. Apply as parametric
          bells, then trust your ears.
        </p>
      </div>
    </div>
    """
  end

  attr :bands, :list, required: true

  defp eq_curve(assigns) do
    ~H"""
    <div class="w-full overflow-hidden">
      {Phoenix.HTML.raw(eq_curve_svg(@bands))}
    </div>
    """
  end

  # ---- spectrogram heatmap ------------------------------------------------

  attr :spectrogram, :map, required: true
  attr :nyquist, :integer, required: true

  defp heatmap(assigns) do
    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4">
      <h3 class="text-sm font-semibold mb-1">Time–Frequency Heatmap</h3>
      <p class="text-xs opacity-50 mb-4">
        How energy at each frequency decays over time (brighter = louder). Up to {@nyquist} Hz.
      </p>
      <div class="flex gap-2">
        <div class="flex flex-col justify-between text-[10px] opacity-50 py-0.5 w-10 text-right shrink-0">
          <span>{format_hz(@nyquist)}</span>
          <span>{format_hz(div(@nyquist, 2))}</span>
          <span>0 Hz</span>
        </div>
        <div class="flex-1 overflow-hidden rounded">
          {Phoenix.HTML.raw(heatmap_svg(@spectrogram))}
          <div class="flex justify-between text-[10px] opacity-50 mt-1">
            <span>0 ms</span>
            <span>time →</span>
            <span>{List.last(@spectrogram.times)} ms</span>
          </div>
        </div>
      </div>
      <.heatmap_legend />
    </div>
    """
  end

  defp heatmap_legend(assigns) do
    ~H"""
    <div class="flex items-center gap-2 mt-3">
      <span class="text-[10px] opacity-50">-80 dB</span>
      <div
        class="h-2 flex-1 rounded"
        style="background: linear-gradient(to right, #0b1020, #3b0f70, #8c2981, #de4968, #fe9f6d, #fcfdbf)"
      >
      </div>
      <span class="text-[10px] opacity-50">0 dB</span>
    </div>
    """
  end

  # ---- SVG builders -------------------------------------------------------

  @eq_w 920
  @eq_h 160

  defp eq_curve_svg(bands) do
    # Composite gain curve across a log frequency axis (20 Hz – 20 kHz).
    f_min = :math.log10(20)
    f_max = :math.log10(20_000)
    mid = @eq_h / 2

    points =
      0..200
      |> Enum.map(fn i ->
        lf = f_min + (f_max - f_min) * i / 200
        freq = :math.pow(10, lf)
        gain = total_gain_at(bands, freq)
        x = i / 200 * @eq_w
        # +12..-12 dB range mapped to full height
        y = mid - gain / 12.0 * (mid - 8)
        {x, y, gain}
      end)

    path =
      points
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {{x, y, _g}, i} ->
        cmd = if i == 0, do: "M", else: "L"
        "#{cmd}#{fnum(x)},#{fnum(y)}"
      end)

    markers =
      Enum.map_join(bands, "", fn b ->
        f_min = :math.log10(20)
        f_max = :math.log10(20_000)
        x = (:math.log10(b.center) - f_min) / (f_max - f_min) * @eq_w

        "<line x1=\"#{fnum(x)}\" y1=\"0\" x2=\"#{fnum(x)}\" y2=\"#{@eq_h}\" stroke=\"currentColor\" stroke-opacity=\"0.1\" />" <>
          "<text x=\"#{fnum(x + 3)}\" y=\"12\" font-size=\"9\" fill=\"currentColor\" fill-opacity=\"0.5\">#{format_hz(b.center)}</text>"
      end)

    """
    <svg viewBox="0 0 #{@eq_w} #{@eq_h}" class="w-full h-auto" preserveAspectRatio="none">
      <line x1="0" y1="#{mid}" x2="#{@eq_w}" y2="#{mid}" stroke="currentColor" stroke-opacity="0.2" stroke-dasharray="4 4" />
      #{markers}
      <path d="#{path}" fill="none" stroke="var(--color-error, #e11d48)" stroke-width="2" />
    </svg>
    """
  end

  # Sum of each band's bell response (in dB) at a given frequency.
  defp total_gain_at(bands, freq) do
    Enum.reduce(bands, 0.0, fn b, acc ->
      ratio = :math.log(freq / b.center) / :math.log(2)
      # bell shape in octaves, width set by Q
      bw = 1.0 / b.q
      response = :math.exp(-(ratio * ratio) / (2 * bw * bw))
      acc + b.gain_db * response
    end)
  end

  @hm_w 920
  @hm_h 220

  defp heatmap_svg(%{cells: cells, rows: rows, cols: cols}) do
    cell_w = @hm_w / max(cols, 1)
    cell_h = @hm_h / max(rows, 1)

    rects =
      cells
      |> Enum.with_index()
      |> Enum.map_join("", fn {row, r} ->
        row
        |> Enum.with_index()
        |> Enum.map_join("", fn {db, c} ->
          x = c * cell_w
          y = r * cell_h

          "<rect x=\"#{fnum(x)}\" y=\"#{fnum(y)}\" width=\"#{fnum(cell_w + 0.6)}\" height=\"#{fnum(cell_h + 0.6)}\" fill=\"#{magma(db)}\" />"
        end)
      end)

    """
    <svg viewBox="0 0 #{@hm_w} #{@hm_h}" class="w-full h-auto" preserveAspectRatio="none">
      #{rects}
    </svg>
    """
  end

  # Approximate 'magma' colormap for a dB value in [-80, 0].
  defp magma(db) do
    t = (db + 80.0) / 80.0
    t = t |> max(0.0) |> min(1.0)

    stops = [
      {0.0, {11, 16, 32}},
      {0.25, {59, 15, 112}},
      {0.5, {140, 41, 129}},
      {0.7, {222, 73, 104}},
      {0.85, {254, 159, 109}},
      {1.0, {252, 253, 191}}
    ]

    {r, g, b} = interp_color(stops, t)
    "rgb(#{r},#{g},#{b})"
  end

  defp interp_color([{_p0, c0}], _t), do: c0

  defp interp_color([{p0, c0}, {p1, c1} | rest], t) do
    if t <= p1 do
      frac = if p1 == p0, do: 0.0, else: (t - p0) / (p1 - p0)
      {r0, g0, b0} = c0
      {r1, g1, b1} = c1

      {
        round(r0 + (r1 - r0) * frac),
        round(g0 + (g1 - g0) * frac),
        round(b0 + (b1 - b0) * frac)
      }
    else
      interp_color([{p1, c1} | rest], t)
    end
  end

  # ---- formatting helpers -------------------------------------------------

  defp bar_width(nil, _max), do: 0
  defp bar_width(rt, max), do: Float.round(min(rt / max, 1.0) * 100, 1)

  defp rt_label(nil), do: "–"
  defp rt_label(rt), do: "#{format_number(rt, 2)} s"

  defp format_hz(hz) when hz >= 1000, do: "#{Float.round(hz / 1000, 1)}k"
  defp format_hz(hz), do: "#{round(hz)}"

  defp format_number(nil, _), do: "–"

  defp format_number(value, decimals),
    do: :erlang.float_to_binary(value * 1.0, decimals: decimals)

  defp fnum(value), do: :erlang.float_to_binary(value * 1.0, decimals: 1)
end
