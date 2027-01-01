defmodule AudioModeler.IR.Profile do
  @moduledoc """
  High-level acoustic profile for a single impulse-response file.

  Combines file metadata, reverberation times, clarity metrics, and downsampled
  display series (waveform + EDC) into one struct that the UI can render
  directly. This is the main entry point used by the LiveView.
  """

  alias AudioModeler.IR.Bands
  alias AudioModeler.IR.Decay
  alias AudioModeler.IR.EQ
  alias AudioModeler.IR.Levels
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.Metrics
  alias AudioModeler.IR.SignalMetrics
  alias AudioModeler.IR.Spectrogram
  alias AudioModeler.IR.SpectrumMetrics
  alias AudioModeler.IR.SpectrumSummary
  alias AudioModeler.IR.StereoMetrics

  defmodule FrequencyAnalysis do
    @moduledoc "A frequency-domain IR analysis result."

    alias AudioModeler.IR.Bands
    alias AudioModeler.IR.EQ
    alias AudioModeler.IR.Spectrogram

    @enforce_keys [:name, :sample_rate, :nyquist, :bands, :eq, :spectrogram]
    defstruct [:name, :sample_rate, :nyquist, :bands, :eq, :spectrogram]

    @type t :: %__MODULE__{
            name: String.t(),
            sample_rate: pos_integer(),
            nyquist: pos_integer(),
            bands: [Bands.Band.t()],
            eq: EQ.t(),
            spectrogram: Spectrogram.Result.t()
          }
  end

  defmodule Point do
    @moduledoc "A downsampled chart point."

    @enforce_keys [:t, :v]
    defstruct [:t, :v]

    @type t :: %__MODULE__{t: float(), v: float()}
  end

  defstruct [
    :name,
    :path,
    :sample_rate,
    :channels,
    :bits_per_sample,
    :duration_ms,
    :reverb,
    :clarity,
    :levels,
    :stereo,
    :spectrum,
    :waveform,
    :edc,
    :interpretation
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          path: Path.t(),
          sample_rate: pos_integer(),
          channels: pos_integer(),
          bits_per_sample: pos_integer(),
          duration_ms: float(),
          reverb: Decay.Times.t(),
          clarity: Metrics.Clarity.t(),
          levels: Levels.t(),
          stereo: StereoMetrics.t(),
          spectrum: SpectrumSummary.t(),
          waveform: [Point.t()],
          edc: [Point.t()],
          interpretation: [String.t()] | nil
        }

  @display_points 480

  @doc """
  Builds a full acoustic profile from a WAV file path.
  """
  @spec analyze(Path.t()) :: {:ok, t()} | {:error, term()}
  def analyze(path) do
    with {:ok, ir} <- Loader.load(path) do
      h = Loader.mono(ir)
      reverb = Decay.reverberation_times(h, ir.sample_rate)
      clarity = Metrics.clarity(h, ir.sample_rate)
      levels = SignalMetrics.levels(h)
      spectrum = SpectrumMetrics.analyze(h, ir.sample_rate)
      edc = Decay.edc_db(h)

      stereo =
        case ir.channels do
          2 ->
            left = ir.samples[0]
            right = ir.samples[1]
            SignalMetrics.stereo(left, right)

          _ ->
            SignalMetrics.stereo(h, h)
        end

      profile = %__MODULE__{
        name: Path.basename(path),
        path: path,
        sample_rate: ir.sample_rate,
        channels: ir.channels,
        bits_per_sample: ir.bits_per_sample,
        duration_ms: ir.duration_ms,
        reverb: reverb,
        clarity: clarity,
        levels: levels,
        stereo: stereo,
        spectrum: spectrum,
        waveform: downsample(h, ir.sample_rate),
        edc: downsample(edc, ir.sample_rate, absolute: true),
        interpretation: interpret(reverb, clarity)
      }

      {:ok, profile}
    end
  end

  @doc """
  Builds the frequency-domain analysis from a WAV file path.

  Returns `{:ok, map}` with `:name`, `:sample_rate`, octave `:bands`, the EQ
  advisor output (`:eq`), and a `:spectrogram` heatmap.
  """
  @spec analyze_frequency(Path.t()) :: {:ok, FrequencyAnalysis.t()} | {:error, term()}
  def analyze_frequency(path) do
    with {:ok, ir} <- Loader.load(path) do
      h = Loader.mono(ir)
      bands = Bands.analyze(h, ir.sample_rate)
      spectrum = SpectrumMetrics.analyze(h, ir.sample_rate)

      {:ok,
       %FrequencyAnalysis{
         name: Path.basename(path),
         sample_rate: ir.sample_rate,
         nyquist: div(ir.sample_rate, 2),
         bands: bands,
         eq: EQ.suggest(bands, spectrum.resonance_peaks),
         spectrogram: Spectrogram.compute(h, ir.sample_rate)
       }}
    end
  end

  @doc "Downsamples a 1-D tensor into `Profile.Point` chart points."
  @spec downsample(Nx.Tensor.t(), pos_integer(), keyword()) :: [Point.t()]
  def downsample(tensor, sample_rate, _opts \\ []) do
    frames = Nx.size(tensor)
    step = max(div(frames, @display_points), 1)

    # Stride in Nx first so we only transfer the reduced series out of the backend.
    values = tensor[0..-1//step] |> Nx.to_flat_list()

    values
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      %Point{t: i * step / sample_rate * 1000.0, v: v}
    end)
  end

  # Produce short human-readable notes about the room's character.
  defp interpret(reverb, clarity) do
    []
    |> reverb_note(reverb)
    |> clarity_note(clarity)
    |> Enum.reverse()
  end

  defp reverb_note(notes, %Decay.Times{t30: %Decay.Fit{seconds: nil}}),
    do: ["Reverb time could not be reliably estimated." | notes]

  defp reverb_note(notes, %Decay.Times{t30: %Decay.Fit{seconds: t30}}) do
    note =
      cond do
        t30 < 0.3 -> "Very short reverberation (#{fmt(t30)} s) — a dry, well-damped space."
        t30 < 0.6 -> "Short reverberation (#{fmt(t30)} s) — good for speech clarity."
        t30 < 1.2 -> "Moderate reverberation (#{fmt(t30)} s) — a lively room."
        t30 < 2.0 -> "Long reverberation (#{fmt(t30)} s) — reverberant, hall-like."
        true -> "Very long reverberation (#{fmt(t30)} s) — strongly echoic space."
      end

    [note | notes]
  end

  defp clarity_note(notes, %Metrics.Clarity{c50: c50}) do
    note =
      cond do
        c50 >= 2.0 -> "High speech clarity (C50 #{fmt(c50)} dB)."
        c50 >= -2.0 -> "Balanced clarity (C50 #{fmt(c50)} dB)."
        true -> "Low speech clarity (C50 #{fmt(c50)} dB) — speech may be hard to follow."
      end

    [note | notes]
  end

  defp fmt(value), do: :erlang.float_to_binary(value * 1.0, decimals: 2)
end
