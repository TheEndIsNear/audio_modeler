defmodule AudioModelerWeb.PageController do
  use AudioModelerWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
