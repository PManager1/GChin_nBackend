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

  # GET /merchant/card.pdf: the driver card print sheet (UdoWeb.MerchantLive.card_pdf/2).
  # Same store as /merchant shows (UdoWeb.MerchantLive.merchant/1): the signed-in owner's own
  # seat and code, or the sample store. Never a ?code= in the URL, so nobody can download
  # someone else's card. A real seat gets no card until Jay confirms it.
  def merchant_card(conn, _params) do
    merchant_pdf(conn, fn m -> {"driver-card-#{m.code}.pdf", UdoWeb.MerchantLive.card_pdf(m.store.name, m.code)} end)
  end

  # GET /merchant/slips.pdf: 8 order-direct bag slips (UdoWeb.MerchantLive.slips_pdf/2) with the
  # company name from site variables. Same store and same lock as the driver card.
  def merchant_slips(conn, _params) do
    merchant_pdf(conn, fn m ->
      {"order-direct-slips-#{m.code}.pdf", UdoWeb.MerchantLive.slips_pdf(m.store.name, Udo.SiteVariables.company_name())}
    end)
  end

  defp merchant_pdf(conn, make) do
    user =
      case get_session(conn, "user_token") do
        nil -> nil
        token -> Udo.Auth.get_user_by_session_token(token)
      end

    m = UdoWeb.MerchantLive.merchant(user)
    conn = put_resp_header(conn, "cache-control", "private, no-store")

    if m.cards? do
      {filename, pdf} = make.(m)
      send_download(conn, {:binary, pdf}, filename: filename, content_type: "application/pdf")
    else
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(:forbidden, "Your driver card unlocks once Jay approves your store.")
    end
  end
end
