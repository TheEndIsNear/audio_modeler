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
  alias AudioModeler.IR.Loader
  alias AudioModeler.IR.Metrics
  alias AudioModeler.IR.Spectrogram

  defstruct [
    :name,
    :path,
    :sample_rate,
    :channels,
    :bits_per_sample,
    :duration_ms,
    :reverb,
    :clarity,
    :waveform,
    :edc,
    :interpretation
  ]

  @type t :: %__MODULE__{}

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
      edc = Decay.edc_db(h)

      profile = %__MODULE__{
        name: Path.basename(path),
        path: path,
        sample_rate: ir.sample_rate,
        channels: ir.channels,
        bits_per_sample: ir.bits_per_sample,
        duration_ms: ir.duration_ms,
        reverb: reverb,
        clarity: clarity,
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
  @spec analyze_frequency(Path.t()) :: {:ok, map()} | {:error, term()}
  def analyze_frequency(path) do
    with {:ok, ir} <- Loader.load(path) do
      h = Loader.mono(ir)
      bands = Bands.analyze(h, ir.sample_rate)

      {:ok,
       %{
         name: Path.basename(path),
         sample_rate: ir.sample_rate,
         nyquist: div(ir.sample_rate, 2),
         bands: bands,
         eq: EQ.suggest(bands),
         spectrogram: Spectrogram.compute(h, ir.sample_rate)
       }}
    end
  end

  @doc "Downsamples a 1-D tensor into `[%{t: ms, v: value}]` points for charts."
  @spec downsample(Nx.Tensor.t(), pos_integer(), keyword()) :: [map()]
  def downsample(tensor, sample_rate, opts \\ []) do
    frames = Nx.size(tensor)
    step = max(div(frames, @display_points), 1)
    values = Nx.to_flat_list(tensor)
    absolute? = Keyword.get(opts, :absolute, false)

    values
    |> Enum.take_every(step)
    |> Enum.with_index()
    |> Enum.map(fn {v, i} ->
      value = if absolute?, do: v, else: v
      %{t: i * step / sample_rate * 1000.0, v: value}
    end)
  end

  # Produce short human-readable notes about the room's character.
  defp interpret(reverb, clarity) do
    []
    |> reverb_note(reverb)
    |> clarity_note(clarity)
    |> Enum.reverse()
  end

  defp reverb_note(notes, %{t30: %{seconds: nil}}),
    do: ["Reverb time could not be reliably estimated." | notes]

  defp reverb_note(notes, %{t30: %{seconds: t30}}) do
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

  defp clarity_note(notes, %{c50: c50}) do
    note =
      cond do
        c50 >= 2.0 -> "High speech clarity (C50 #{fmt(c50)} dB)."
        c50 >= -2.0 -> "Balanced clarity (C50 #{fmt(c50)} dB)."
        true -> "Low speech clarity (C50 #{fmt(c50)} dB) — speech may be hard to follow."
      end

    [note | notes]
  end

  defp fmt(nil), do: "–"
  defp fmt(value), do: :erlang.float_to_binary(value * 1.0, decimals: 2)
end
