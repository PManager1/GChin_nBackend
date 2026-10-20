defmodule UdoWeb.PageControllerTest do
  use UdoWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Peace of mind from prototype to production"
  end

  test "old /admin links go to the same page under /a", %{conn: conn} do
    assert redirected_to(get(conn, "/admin")) == "/a"
    assert redirected_to(get(build_conn(), "/admin/leads?kind=restaurant")) == "/a/leads?kind=restaurant"
    assert redirected_to(get(build_conn(), "/admin/refer/42")) == "/a/refer/42"
  end

  test "favicon files are served", %{conn: conn} do
    assert get(conn, "/favicon/favicon-32x32.png").status == 200
    assert get(build_conn(), "/favicon/favicon.svg").status == 200
    assert get(build_conn(), "/favicon/site.webmanifest").status == 200
    assert get(build_conn(), "/favicon.ico").status == 200
  end

  # Google can pick up /favicon.ico at the root, so it must be the same icon the page links to.
  test "root /favicon.ico is the same file as /favicon/favicon.ico", %{conn: conn} do
    assert get(conn, "/favicon.ico").resp_body == get(build_conn(), "/favicon/favicon.ico").resp_body
  end
end
