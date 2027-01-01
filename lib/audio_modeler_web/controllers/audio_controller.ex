defmodule AudioModelerWeb.AudioController do
  @moduledoc """
  Serves auralized WAV audio (dry / in-room / in-room+EQ) for a given impulse
  response and dry source. The in-room+EQ variant accepts an optional `eq`
  parameter (`center:gain:q,...`); without it the suggested EQ is used.
  """
  use AudioModelerWeb, :controller

  alias AudioModeler.Auralize

  def show(conn, %{"file" => file, "source" => source, "variant" => variant} = params) do
    result =
      case variant do
        "dry" -> Auralize.base_wav(file, source, :dry)
        "wet" -> Auralize.base_wav(file, source, :wet)
        "eq" -> Auralize.eq_wav(file, source, eq_spec(file, params))
        _ -> {:error, :unknown_variant}
      end

    send_wav(conn, result)
  end

  def show(conn, _params), do: send_resp(conn, 400, "missing parameters")

  @doc "Serves the raw impulse response as a mono WAV for playback and live convolution."
  def ir(conn, %{"file" => file}), do: send_wav(conn, Auralize.ir_wav(file))
  def ir(conn, _params), do: send_resp(conn, 400, "missing parameters")

  defp eq_spec(file, params) do
    bands =
      case Map.get(params, "eq") do
        nil -> Auralize.suggested_bands(file)
        str -> Auralize.parse_eq(str)
      end

    %AudioModeler.Filter.Spec{
      bands: bands,
      hpf: parse_freq(Map.get(params, "hpf")),
      lpf: parse_freq(Map.get(params, "lpf"))
    }
  end

  defp parse_freq(nil), do: nil

  defp parse_freq(str) do
    case Float.parse(str) do
      {f, _} when f > 0 -> f
      _ -> nil
    end
  end

  defp send_wav(conn, {:ok, binary}) do
    conn
    |> put_resp_content_type("audio/wav")
    |> put_resp_header("cache-control", "private, max-age=600")
    |> send_resp(200, binary)
  end

  defp send_wav(conn, {:error, :unknown_variant}),
    do: send_resp(conn, 400, "unknown variant")

  defp send_wav(conn, {:error, reason}),
    do: send_resp(conn, 404, "could not render audio: #{inspect(reason)}")
end
