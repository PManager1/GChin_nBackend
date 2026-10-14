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

  # The claim page moved from /storeclaim to /claimstore. Permanent (301), so search engines
  # move it too; keeps the query, so old ?ref= links still credit the referrer.
  def old_storeclaim(conn, _params) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn
    |> put_status(:moved_permanently)
    |> redirect(to: "/claimstore" <> query)
  end
end
