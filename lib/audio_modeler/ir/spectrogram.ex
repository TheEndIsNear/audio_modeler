defmodule AudioModeler.IR.Spectrogram do
  @moduledoc """
  Short-time Fourier transform of an impulse response for time–frequency display.

  Produces a compact magnitude matrix (dB, normalized to the peak) suitable for
  rendering as a heatmap: how energy at each frequency decays over time.
  """

  @frame 256
  @hop 128
  @max_frames 140
  @freq_bins 64

  @doc """
  Computes a spectrogram heatmap for a mono IR tensor.

  Returns a map with:

    * `:cells` – rows ordered high→low frequency, each a list of dB values
      (`-80.0..0.0`) ordered left→right in time
    * `:freqs` – centre frequency (Hz) for each row (high→low)
    * `:times` – start time (ms) for each column
    * `:rows` / `:cols` – matrix dimensions
  """
  @spec compute(Nx.Tensor.t(), pos_integer()) :: map()
  def compute(h, sample_rate) do
    n = Nx.size(h)
    window = hann(@frame)

    starts =
      0
      |> Stream.iterate(&(&1 + @hop))
      |> Enum.take_while(&(&1 + @frame <= n))

    starts = thin(starts, @max_frames)

    columns =
      Enum.map(starts, fn start ->
        frame = h[start..(start + @frame - 1)//1]
        windowed = Nx.multiply(frame, window)
        spectrum = Nx.fft(windowed)
        half = div(@frame, 2)
        mag = spectrum[0..half//1] |> Nx.abs()
        Nx.to_flat_list(mag)
      end)

    peak =
      columns
      |> List.flatten()
      |> Enum.max(fn -> 1.0e-12 end)
      |> max(1.0e-12)

    # columns: list (time) of lists (freq low→high). Reduce freq resolution and
    # transpose into rows ordered high→low for display.
    bin_count = div(@frame, 2) + 1
    group = max(div(bin_count, @freq_bins), 1)

    freq_rows =
      0..(bin_count - 1)//group
      |> Enum.map(fn lo ->
        hi = min(lo + group - 1, bin_count - 1)
        center_bin = (lo + hi) / 2
        center_bin * sample_rate / @frame
      end)

    cells =
      for lo <- 0..(bin_count - 1)//group do
        hi = min(lo + group - 1, bin_count - 1)

        for col <- columns do
          slice = Enum.slice(col, lo..hi)
          avg = Enum.sum(slice) / length(slice)
          db = 20.0 * :math.log10(max(avg, 1.0e-12) / peak)
          Float.round(max(db, -80.0), 1)
        end
      end

    # reverse so highest frequency is the top row
    cells = Enum.reverse(cells)
    freqs = Enum.reverse(freq_rows)

    times = Enum.map(starts, fn s -> Float.round(s / sample_rate * 1000.0, 1) end)

    %{
      cells: cells,
      freqs: freqs,
      times: times,
      rows: length(cells),
      cols: length(columns)
    }
  end

  @doc "Spectrogram computed directly from a loaded IR (mono mix)."
  @spec compute(AudioModeler.IR.Loader.t()) :: map()
  def compute(%AudioModeler.IR.Loader{} = ir) do
    compute(AudioModeler.IR.Loader.mono(ir), ir.sample_rate)
  end

  defp hann(size) do
    Nx.iota({size})
    |> Nx.multiply(2.0 * :math.pi() / (size - 1))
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
