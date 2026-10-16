defmodule UdoWeb.LegalControllerTest do
  use UdoWeb.ConnCase

  test "GET /legal goes to the privacy policy", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/legal")) == "/legal/privacy-policy"
  end

  for {slug, title} <- [
        {"privacy-policy", "Privacy Policy"},
        {"terms-of-service", "Terms of Service"},
        {"trademarks", "Trademarks"}
      ] do
    test "GET /legal/#{slug} shows its section with the menu link marked active", %{conn: conn} do
      html = html_response(get(conn, "/legal/#{unquote(slug)}"), 200)
      doc = LazyHTML.from_document(html)

      assert html =~ "<title"
      assert html =~ "#{unquote(title)} | Legal"
      assert String.trim(LazyHTML.text(LazyHTML.query(doc, "#legal-title"))) == unquote(title)

      active = LazyHTML.query(doc, ~s(#legal-menu a[aria-current="page"]))
      assert LazyHTML.attribute(active, "href") == ["/legal/#{unquote(slug)}"]
      # One menu link per section, and only one is marked active.
      assert Enum.count(LazyHTML.query(doc, "#legal-menu a")) == 3
    end
  end

  test "the old /privacy page goes to the privacy policy for good", %{conn: conn} do
    conn = get(conn, "/privacy")
    assert conn.status == 301
    assert redirected_to(conn, 301) == "/legal/privacy-policy"
  end

  test "an unknown section goes back to the privacy policy", %{conn: conn} do
    assert redirected_to(get(conn, "/legal/nope")) == "/legal/privacy-policy"
  end
end
