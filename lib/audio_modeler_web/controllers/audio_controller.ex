defmodule AudioModelerWeb.AudioController do
  @moduledoc """
  Serves auralized WAV audio (dry / in-room / in-room+EQ) for a given impulse
  response and dry source.
  """
  use AudioModelerWeb, :controller

  alias AudioModeler.Auralize

  @variants %{"dry" => :dry, "wet" => :wet, "eq" => :eq}

  def show(conn, %{"file" => file, "source" => source, "variant" => variant}) do
    case Map.fetch(@variants, variant) do
      {:ok, v} -> send_variant(conn, file, source, v)
      :error -> send_resp(conn, 400, "unknown variant")
    end
  end

  def show(conn, _params), do: send_resp(conn, 400, "missing parameters")

  defp send_variant(conn, file, source, variant) do
    case Auralize.wav(file, source, variant) do
      {:ok, binary} ->
        conn
        |> put_resp_content_type("audio/wav")
        |> put_resp_header("cache-control", "private, max-age=600")
        |> send_resp(200, binary)

      {:error, reason} ->
        send_resp(conn, 404, "could not render audio: #{inspect(reason)}")
    end
  end
end
