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

  # GET /merchant/card.pdf: the driver card print sheet (UdoWeb.MerchantLive.card_pdf/0).
  # Sample store for now. With real data, build it from the signed-in merchant's own code
  # only, never a ?code= in the URL, so nobody can download someone else's card.
  def merchant_card(conn, _params) do
    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> send_download({:binary, UdoWeb.MerchantLive.card_pdf()},
      filename: "driver-card-K7P2.pdf",
      content_type: "application/pdf"
    )
  end
end
