defmodule UdoWeb.Api.ReferralController do
  use UdoWeb, :controller

  # Referral codes. For now: the admin CSV export of /admin/refer.
  # The user API and the /r/:code link page are added here later.

  require Logger

  alias Udo.Admin.AdminUsers
  alias Udo.Referrals

  @csv_page 1000
  @csv_header ~w(name role code pending qualified rejected total joined referred_by referred_at)

  # GET /admin/refer/export.csv — the list with the page's current filters, every page.
  # Signed-in admins only (403 otherwise).
  def export_csv(conn, params) do
    user = conn |> get_session(:user_token) |> session_user()

    if AdminUsers.admin?(user) do
      Logger.info("[referrals] admin=#{user.id} action=export_csv")
      filters = Referrals.admin_filters(params)

      conn =
        conn
        |> put_resp_content_type("text/csv")
        |> put_resp_header("content-disposition", ~s(attachment; filename="referrals-#{Date.utc_today()}.csv"))
        |> send_chunked(200)

      {:ok, conn} = chunk(conn, csv_line(@csv_header))
      send_pages(conn, filters, 1)
    else
      conn |> put_status(403) |> text("Admins only")
    end
  end

  defp send_pages(conn, filters, page) do
    {rows, _total} = Referrals.admin_list(%{filters | page: page}, per_page: @csv_page)

    lines =
      Enum.map(rows, fn r ->
        csv_line([
          r.name,
          r.role,
          r.code,
          r.pending,
          r.qualified,
          r.rejected,
          r.total,
          r.joined,
          r.referred_by_name,
          r.referred_at
        ])
      end)

    {:ok, conn} = chunk(conn, lines)
    if length(rows) == @csv_page, do: send_pages(conn, filters, page + 1), else: conn
  end

  defp session_user(token) when is_binary(token), do: Udo.Accounts.get_user_by_session_token(token)
  defp session_user(_), do: nil

  defp csv_line(values), do: Enum.map_join(values, ",", &csv_escape/1) <> "\n"

  # Quotes every value; a leading = + - @ gets a ' so spreadsheets don't run it as a formula.
  defp csv_escape(nil), do: ""
  defp csv_escape(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp csv_escape(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)

  defp csv_escape(value) do
    s = to_string(value)
    s = if String.match?(s, ~r/^[=+\-@]/), do: "'" <> s, else: s
    ~s(") <> String.replace(s, ~s("), ~s("")) <> ~s(")
  end
end
