defmodule UdoWeb.PageController do
  use UdoWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end

  # The admin pages moved from /admin/... to /a/... . Keeps the rest of the path and the query.
  def old_admin(conn, params) do
    path = Enum.join(["/a" | params["path"] || []], "/")
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string
    redirect(conn, to: path <> query)
  end
end
