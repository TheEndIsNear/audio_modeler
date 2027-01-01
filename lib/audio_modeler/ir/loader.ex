defmodule AudioModeler.IR.Loader do
  @moduledoc """
  Minimal RIFF/WAVE reader for impulse-response files.

  Supports PCM (16/24/32-bit integer) and IEEE float (32/64-bit) WAV data,
  including the `WAVE_FORMAT_EXTENSIBLE` container. Multi-channel files are
  returned per-channel so the caller can analyze each independently.

  The returned samples are normalized to the `[-1.0, 1.0]` range and returned
  as an `Nx.Tensor` of shape `{channels, frames}` with type `:f32`.
  """

  @format_pcm 0x0001
  @format_float 0x0003
  @format_extensible 0xFFFE

  defstruct [:sample_rate, :channels, :bits_per_sample, :frames, :duration_ms, :samples]

  @type t :: %__MODULE__{
          sample_rate: pos_integer(),
          channels: pos_integer(),
          bits_per_sample: pos_integer(),
          frames: non_neg_integer(),
          duration_ms: float(),
          samples: Nx.Tensor.t()
        }

  @doc """
  Loads a WAV file from `path`.

  Returns `{:ok, %AudioModeler.IR.Loader{}}` or `{:error, reason}`.
  """
  @spec load(Path.t()) :: {:ok, t()} | {:error, term()}
  def load(path) do
    case File.read(path) do
      {:ok, binary} -> parse(binary)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Like `load/1` but raises on error."
  @spec load!(Path.t()) :: t()
  def load!(path) do
    case load(path) do
      {:ok, ir} -> ir
      {:error, reason} -> raise "failed to load IR #{path}: #{inspect(reason)}"
    end
  end

  @doc """
  Collapses a multi-channel IR to a single mono tensor of shape `{frames}`.

  For 1–2 channel files the channels are averaged. Four-channel files are
  treated as Ambisonic B-format (W, X, Y, Z) and the omnidirectional **W**
  channel is used, which is the correct signal for reverberation and clarity
  analysis (averaging the bipolar X/Y/Z components would corrupt the result).
  """
  @spec mono(t()) :: Nx.Tensor.t()
  def mono(%__MODULE__{samples: samples, channels: 1}), do: Nx.squeeze(samples, axes: [0])
  def mono(%__MODULE__{samples: samples, channels: 4}), do: samples[0]
  def mono(%__MODULE__{samples: samples}), do: Nx.mean(samples, axes: [0])

  defp parse(<<"RIFF", _size::little-32, "WAVE", rest::binary>>) do
    parse_chunks(rest, %{fmt: nil, data: nil})
  end

  defp parse(_), do: {:error, :not_a_riff_wave}

  defp parse_chunks(<<>>, acc), do: finalize(acc)

  defp parse_chunks(<<id::binary-size(4), size::little-32, body::binary>>, acc) do
    pad = rem(size, 2)
    <<chunk::binary-size(^size), _pad::binary-size(^pad), tail::binary>> = body

    acc =
      case id do
        "fmt " -> %{acc | fmt: parse_fmt(chunk)}
        "data" -> %{acc | data: chunk}
        _ -> acc
      end

    parse_chunks(tail, acc)
  end

  defp parse_chunks(_partial, acc), do: finalize(acc)

  defp parse_fmt(
         <<format::little-16, channels::little-16, sample_rate::little-32, _byte_rate::little-32,
           _block_align::little-16, bits::little-16, rest::binary>>
       ) do
    actual_format =
      case {format, rest} do
        {@format_extensible,
         <<_cb::little-16, _valid::little-16, _mask::little-32, sub::little-16, _guid::binary>>} ->
          sub

        _ ->
          format
      end

    %{format: actual_format, channels: channels, sample_rate: sample_rate, bits: bits}
  end

  defp finalize(%{fmt: nil}), do: {:error, :missing_fmt_chunk}
  defp finalize(%{data: nil}), do: {:error, :missing_data_chunk}

  defp finalize(%{fmt: fmt, data: data}) do
    with {:ok, flat} <- decode_samples(data, fmt) do
      %{channels: channels, sample_rate: sample_rate, bits: bits} = fmt
      frames = div(Nx.size(flat), channels)

      samples =
        flat
        |> Nx.reshape({frames, channels})
        |> Nx.transpose()

      {:ok,
       %__MODULE__{
         sample_rate: sample_rate,
         channels: channels,
         bits_per_sample: bits,
         frames: frames,
         duration_ms: frames / sample_rate * 1000.0,
         samples: samples
       }}
    end
  end

  defp decode_samples(data, %{format: @format_float, bits: 32}) do
    {:ok, Nx.from_binary(data, :f32)}
  end

  defp decode_samples(data, %{format: @format_float, bits: 64}) do
    {:ok, Nx.as_type(Nx.from_binary(data, :f64), :f32)}
  end

  defp decode_samples(data, %{format: @format_pcm, bits: 16}) do
    scaled = Nx.divide(Nx.as_type(Nx.from_binary(data, :s16), :f32), 32_768.0)
    {:ok, scaled}
  end

  defp decode_samples(data, %{format: @format_pcm, bits: 24}) do
    values =
      for <<b0, b1, b2 <- data>> do
        <<v::little-signed-32>> = <<0, b0, b1, b2>>
        v / 2_147_483_648.0
      end

    {:ok, Nx.tensor(values, type: :f32)}
  end

  defp decode_samples(data, %{format: @format_pcm, bits: 32}) do
    scaled = Nx.divide(Nx.as_type(Nx.from_binary(data, :s32), :f32), 2_147_483_648.0)
    {:ok, scaled}
  end

  defp decode_samples(_data, %{format: format, bits: bits}) do
    {:error, {:unsupported_format, format, bits}}
  end
end
