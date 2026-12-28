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
        "eq" -> Auralize.eq_wav(file, source, eq_bands(params))
        _ -> {:error, :unknown_variant}
      end

    send_wav(conn, result)
  end

  def show(conn, _params), do: send_resp(conn, 400, "missing parameters")

  defp eq_bands(params) do
    case Map.get(params, "eq") do
      nil -> :suggested
      str -> Auralize.parse_eq(str)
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
