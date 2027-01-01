defmodule AudioModeler.IR.Spectrogram do
  @moduledoc """
  Short-time Fourier transform of an impulse response for time–frequency display.

  Produces a compact magnitude matrix (dB, normalized to the peak) suitable for
  rendering as a heatmap: how energy at each frequency decays over time.

  All frames are gathered and transformed in a single batched pass on the native
  backend, and the dB conversion happens in Nx, so only the small display-sized
  matrix is transferred back to Elixir.
  """

  import Nx.Defn

  @frame 256
  @hop 128
  @max_frames 140
  @freq_rows 64

  defmodule Result do
    @moduledoc "A computed time-frequency spectrogram."

    @enforce_keys [:cells, :freqs, :times, :rows, :cols]
    defstruct [:cells, :freqs, :times, :rows, :cols]

    @type t :: %__MODULE__{
            cells: [[float()]],
            freqs: [float()],
            times: [float()],
            rows: pos_integer(),
            cols: pos_integer()
          }
  end

  @hann_step 2.0 * :math.pi() / (@frame - 1)

  @doc """
  Computes a spectrogram heatmap for a mono IR tensor.

  Returns a map with:

    * `:cells` – rows ordered high→low frequency, each a list of dB values
      (`-80.0..0.0`) ordered left→right in time
    * `:freqs` – centre frequency (Hz) for each row (high→low)
    * `:times` – start time (ms) for each column
    * `:rows` / `:cols` – matrix dimensions
  """
  @spec compute(Nx.Tensor.t(), pos_integer()) :: Result.t()
  def compute(h, sample_rate) do
    n = Nx.size(h)

    starts =
      0
      |> Stream.iterate(&(&1 + @hop))
      |> Enum.take_while(&(&1 + @frame <= n))
      |> thin(@max_frames)

    # Index matrix {frames, @frame} of absolute sample positions for one gather.
    index =
      starts
      |> Enum.map(fn s -> Enum.to_list(s..(s + @frame - 1)) end)
      |> Nx.tensor(type: :s64)

    db = spectrogram_db(h, index)

    cells = Nx.to_list(db)

    group = div(div(@frame, 2), @freq_rows)

    freqs =
      for row <- (@freq_rows - 1)..0//-1 do
        center_bin = row * group + (group - 1) / 2
        center_bin * sample_rate / @frame
      end

    times = Enum.map(starts, fn s -> Float.round(s / sample_rate * 1000.0, 1) end)

    %Result{
      cells: cells,
      freqs: freqs,
      times: times,
      rows: @freq_rows,
      cols: length(starts)
    }
  end

  @doc "Spectrogram computed directly from a loaded IR (mono mix)."
  @spec compute(AudioModeler.IR.Loader.t()) :: Result.t()
  def compute(%AudioModeler.IR.Loader{} = ir) do
    compute(AudioModeler.IR.Loader.mono(ir), ir.sample_rate)
  end

  # Gather frames, window, FFT, magnitude -> dB; returns {@freq_rows, frames}
  # ordered high→low frequency, clamped to [-80, 0] dB. Frequency bins are
  # mean-pooled down to @freq_rows to keep the rendered heatmap light.
  defnp spectrogram_db(h, index) do
    window = hann(@frame)
    half = div(@frame, 2)
    group = div(half, @freq_rows)

    frames = Nx.take(h, index)

    mags =
      frames
      |> Nx.multiply(window)
      |> Nx.fft()
      |> Nx.slice_along_axis(0, half, axis: 1)
      |> Nx.abs()
      |> Nx.reshape({:auto, @freq_rows, group})
      |> Nx.mean(axes: [2])

    peak = Nx.max(Nx.reduce_max(mags), 1.0e-12)
    db = 20.0 * Nx.log10(Nx.max(mags / peak, 1.0e-12))

    db
    |> Nx.max(-80.0)
    |> Nx.transpose()
    |> Nx.reverse(axes: [0])
  end

  defnp hann(size) do
    Nx.iota({size})
    |> Nx.multiply(@hann_step)
    |> Nx.cos()
    |> Nx.multiply(-0.5)
    |> Nx.add(0.5)
  end

  # Keep at most `max` evenly spaced elements.
  defp thin(list, max) do
    len = length(list)

    if len <= max do
      list
    else
      step = len / max
      0..(max - 1) |> Enum.map(fn i -> Enum.at(list, round(i * step)) end)
    end
  end
end
