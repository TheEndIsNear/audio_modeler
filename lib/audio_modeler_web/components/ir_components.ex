defmodule AudioModelerWeb.IRComponents do
  @moduledoc """
  Shared UI pieces for the impulse-response analysis pages: the page tabs and
  the file-selection sidebar. Keeping these here lets the Overview and
  Frequency pages stay visually and behaviourally consistent.
  """
  use Phoenix.Component

  alias Phoenix.LiveView.JS

  @doc """
  Renders the top navigation tabs, preserving the selected file via the query
  string so switching pages keeps the same IR in view.
  """
  attr :active, :atom, required: true, doc: ":overview or :frequency"
  attr :selected, :string, default: nil

  def tabs(assigns) do
    ~H"""
    <nav class="flex items-center gap-1 border-b border-base-300 mb-6">
      <.tab_link label="Overview" to={ir_path("/ir", @selected)} active={@active == :overview} />
      <.tab_link
        label="Frequency & EQ"
        to={ir_path("/ir/frequency", @selected)}
        active={@active == :frequency}
      />
      <.tab_link
        label="Auralize"
        to={ir_path("/ir/auralize", @selected)}
        active={@active == :auralize}
      />
    </nav>
    """
  end

  attr :label, :string, required: true
  attr :to, :string, required: true
  attr :active, :boolean, required: true

  defp tab_link(assigns) do
    ~H"""
    <.link
      navigate={@to}
      class={[
        "px-4 py-2.5 text-sm font-medium -mb-px border-b-2 transition-colors",
        if(@active,
          do: "border-primary text-primary",
          else: "border-transparent opacity-60 hover:opacity-100"
        )
      ]}
    >
      {@label}
    </.link>
    """
  end

  @doc """
  Renders the IR file list sidebar. Clicking an entry pushes the `select` event,
  which each LiveView handles by updating the selection and URL.
  """
  attr :files, :list, required: true
  attr :selected, :string, default: nil

  def file_sidebar(assigns) do
    ~H"""
    <aside>
      <h2 class="text-xs font-semibold uppercase tracking-wide opacity-60 mb-2">
        Impulse Responses
      </h2>
      <ul id="ir-list" class="space-y-1">
        <li :for={file <- @files}>
          <button
            id={"ir-#{slug(file.name)}"}
            phx-click={JS.push("select", value: %{name: file.name})}
            class={[
              "w-full text-left px-3 py-2 rounded-lg text-sm transition-colors truncate",
              if(@selected == file.name,
                do: "bg-primary text-primary-content",
                else: "hover:bg-base-200"
              )
            ]}
          >
            {pretty_name(file.name)}
          </button>
        </li>
        <li :if={@files == []} class="text-sm opacity-60 px-3 py-2">
          No IR files found. Run <code phx-no-curly-interpolation>mix ir.fetch_sample</code>.
        </li>
      </ul>
    </aside>
    """
  end

  @doc "Builds an `/ir` path that carries the selected file as a query param."
  def ir_path(base, nil), do: base
  def ir_path(base, file), do: base <> "?file=" <> URI.encode_www_form(file)

  @doc "A CSS-selector-safe slug of a filename for use in DOM ids."
  def slug(name), do: String.replace(name, ~r/[^a-zA-Z0-9]+/, "-")

  @doc "Human-friendly label derived from the dataset filename."
  def pretty_name(name) do
    name
    |> Path.rootname()
    |> String.replace(~r/^h\d+_/, "")
    |> String.replace(~r/_\d+txts$/, "")
    |> String.replace(~r/_(stereo|bformat|mono)$/, "")
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &capitalize_word/1)
  end

  defp capitalize_word(word) do
    if word == String.upcase(word), do: word, else: String.capitalize(word)
  end

  @glossary %{
    "EDT" => %{
      name: "Early Decay Time",
      desc:
        "Reverberation time derived from the first 10 dB of decay, extrapolated to a full 60 dB drop. It tracks the reverberation listeners actually perceive.",
      guide:
        "Close to T20/T30 in a well-behaved room; much shorter means strong early reflections."
    },
    "T20" => %{
      name: "Reverberation Time (T20)",
      desc:
        "RT60 estimate from the −5 to −25 dB slope of the decay curve, extrapolated to 60 dB. More robust than T30 when the noise floor is high.",
      guide:
        "Longer = more reverberant. ~0.3–0.5 s suits speech; 1.5–2.5 s is concert-hall territory."
    },
    "T30" => %{
      name: "Reverberation Time (T30)",
      desc:
        "RT60 estimate from the −5 to −35 dB slope, extrapolated to 60 dB. The standard reverberation-time measure when dynamic range allows.",
      guide:
        "The headline 'how long the room rings' number. Compare against T20 — large gaps signal a non-linear decay."
    },
    "C50" => %{
      name: "Clarity (C50)",
      desc:
        "Ratio of sound energy arriving in the first 50 ms to everything after, in dB. Tuned to speech intelligibility.",
      guide:
        "Higher is clearer. Above ~+2 dB favours intelligible speech; negative values sound muddy."
    },
    "C80" => %{
      name: "Clarity (C80)",
      desc:
        "Ratio of energy in the first 80 ms to the later energy, in dB. The music-oriented counterpart to C50.",
      guide:
        "Higher = more defined/articulate music; very high can feel dry, very low feels washed-out."
    },
    "Ts" => %{
      name: "Centre Time",
      desc:
        "The energy-weighted average arrival time of the impulse response. A single number summarising how 'late' the energy is.",
      guide:
        "Lower means a more direct, clear sound; higher means a more diffuse, reverberant balance."
    },
    "D50" => %{
      name: "Definition (D50)",
      desc: "Fraction of total energy that arrives within the first 50 ms (0–1).",
      guide: "Higher values track better speech definition; closely related to C50."
    }
  }

  @doc "Returns the glossary entry (`:name`, `:desc`, `:guide`) for a parameter key."
  def param_info(key), do: Map.get(@glossary, key)

  @doc """
  Renders a small info icon that reveals an explanatory tooltip on hover/focus.
  Pure CSS (group-hover) so it needs no JavaScript.
  """
  attr :param, :string, required: true

  def info_tooltip(assigns) do
    assigns = assign(assigns, :info, param_info(assigns.param))

    ~H"""
    <span :if={@info} class="group relative inline-flex">
      <button
        type="button"
        aria-label={"What is #{@info.name}?"}
        class="inline-flex items-center justify-center size-4 rounded-full border border-base-300 text-[10px] font-semibold opacity-50 hover:opacity-100 focus:opacity-100 cursor-help"
      >
        i
      </button>
      <span
        role="tooltip"
        class="pointer-events-none absolute left-1/2 top-6 z-20 w-64 -translate-x-1/2 rounded-lg border border-base-300 bg-base-100 p-3 text-left opacity-0 shadow-xl transition-opacity duration-150 group-hover:opacity-100 group-focus-within:opacity-100"
      >
        <span class="block text-xs font-semibold mb-1">{@info.name}</span>
        <span class="block text-xs opacity-80 leading-relaxed">{@info.desc}</span>
        <span class="block text-xs opacity-60 leading-relaxed mt-1.5 italic">{@info.guide}</span>
      </span>
    </span>
    """
  end

  @doc """
  Renders an expanded metric card: parameter name, big value, a plain-language
  descriptor line, a hover tooltip, and an optional low-confidence badge.
  """
  attr :param, :string, required: true
  attr :value, :string, required: true
  attr :unit, :string, default: ""
  attr :descriptor, :string, default: nil
  attr :reliable, :boolean, default: nil

  def metric_card(assigns) do
    assigns = assign(assigns, :info, param_info(assigns.param))

    ~H"""
    <div class="rounded-xl border border-base-300 bg-base-100 p-4 flex flex-col">
      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-1.5 min-w-0">
          <span class="text-xs font-semibold uppercase tracking-wide opacity-60">{@param}</span>
          <.info_tooltip param={@param} />
        </div>
        <span
          :if={@reliable == false}
          class="group/conf relative inline-flex shrink-0"
        >
          <span class="inline-flex items-center gap-1 whitespace-nowrap text-[10px] px-1.5 py-0.5 rounded bg-warning/20 text-warning cursor-help">
            <span class="size-1.5 rounded-full bg-warning"></span> low
          </span>
          <span
            role="tooltip"
            class="pointer-events-none absolute right-0 bottom-6 z-30 w-64 rounded-lg border border-base-300 bg-base-100 p-3 text-left opacity-0 shadow-xl transition-opacity duration-150 group-hover/conf:opacity-100"
          >
            <span class="block text-xs font-semibold mb-1">Low-confidence estimate</span>
            <span class="block text-xs opacity-80 leading-relaxed">
              The decay didn't drop far enough above the noise floor for a clean line fit, so this
              value is an extrapolation. Treat it as indicative, not exact.
            </span>
            <span class="block text-xs opacity-60 leading-relaxed mt-1.5 italic">
              Common with short or noisy impulse responses, especially at low frequencies.
            </span>
          </span>
        </span>
      </div>

      <div class="mt-2 text-2xl font-semibold tabular-nums leading-none">
        {@value}<span class="text-sm font-normal opacity-50 ml-1">{@unit}</span>
      </div>

      <span :if={@info} class="mt-1 text-[11px] font-medium opacity-70">{@info.name}</span>
      <span :if={@descriptor} class="mt-2 text-xs opacity-60 leading-snug">{@descriptor}</span>
    </div>
    """
  end
end
