defmodule AudioModeler.IR.WavEncoder do
  @moduledoc """
  Encodes a mono `Nx` signal (float samples in roughly `[-1, 1]`) into a 16-bit
  PCM WAV binary, used to serve auralized audio to the browser.
  """

  @doc """
  Encodes a 1-D float tensor to a 16-bit PCM mono WAV binary at `sample_rate`.

  Samples are clamped to `[-1, 1]` before quantization.
  """
  @spec encode(Nx.Tensor.t(), pos_integer()) :: binary()
  def encode(samples, sample_rate) do
    pcm =
      samples
      |> Nx.clip(-1.0, 1.0)
      |> Nx.multiply(32_767.0)
      |> Nx.round()
      |> Nx.as_type(:s16)
      |> Nx.to_binary()

    data_size = byte_size(pcm)
    byte_rate = sample_rate * 2
    block_align = 2

    header =
      <<"RIFF", 36 + data_size::little-32, "WAVE", "fmt ", 16::little-32, 1::little-16,
        1::little-16, sample_rate::little-32, byte_rate::little-32, block_align::little-16,
        16::little-16, "data", data_size::little-32>>

    header <> pcm
  end
end
