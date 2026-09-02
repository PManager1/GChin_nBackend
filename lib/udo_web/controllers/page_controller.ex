defmodule UdoWeb.PageController do
  use UdoWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
