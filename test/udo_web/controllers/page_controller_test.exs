defmodule UdoWeb.PageControllerTest do
  use UdoWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Peace of mind from prototype to production"
  end

  test "old /admin links go to the same page under /a", %{conn: conn} do
    assert redirected_to(get(conn, "/admin")) == "/a"

    assert redirected_to(get(build_conn(), "/admin/leads?kind=restaurant")) ==
             "/a/leads?kind=restaurant"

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
    assert get(conn, "/favicon.ico").resp_body ==
             get(build_conn(), "/favicon/favicon.ico").resp_body
  end

  describe "plain pages from priv/pages (blog, landing pages)" do
    # The starter article is a draft: shown here (test) and on localhost, never on the live site.
    @article "/blog/how-much-doordash-charges"

    test "an article is a plain page with its own title, description, header and the real footer",
         %{conn: conn} do
      html = html_response(get(conn, @article), 200)

      assert html =~ "How Much DoorDash Really Charges a Restaurant | "
      assert html =~ ~s(name="description" content="The real cost of DoorDash)
      assert html =~ ~s(rel="canonical" href="https://bigshiftco.com#{@article}")
      # The real site footer (UdoWeb.Layouts.footer/1) is in the first HTML, not loaded later.
      assert html =~ ~s(class="bs-footer")
      assert html =~ ~s(href="/claimstore" class="bs-btn bs-btn-primary")
      assert html =~ ~s(href="/blog">Blog</a>)
      # Markdown became HTML; no LiveView on the page.
      assert html =~ ~r{<h2>\s*The commission\s*</h2>}
      refute html =~ "data-phx-main"
      # Drafts stay out of Google.
      assert html =~ ~s(name="robots" content="noindex")
    end

    test "every page URL is served by the page controller (no other route hides it)" do
      assert UdoWeb.PageController.page_paths() != []

      for path <- UdoWeb.PageController.page_paths() do
        assert %{plug: UdoWeb.PageController, plug_opts: :static_page} =
                 Phoenix.Router.route_info(UdoWeb.Router, "GET", path, "bigshiftco.com"),
               path
      end
    end

    test "/blog lists the articles with title, date and description", %{conn: conn} do
      html = html_response(get(conn, ~p"/blog"), 200)

      assert html =~ ~s(href="#{@article}")
      assert html =~ "How Much DoorDash Really Charges a Restaurant"
      assert html =~ "October 20, 2026"
      assert html =~ ~s(rel="canonical" href="https://bigshiftco.com/blog")
      assert html =~ ~s(class="bs-footer")
    end

    test "sitemap.xml lists the public pages with the live address, never drafts", %{conn: conn} do
      conn = get(conn, "/sitemap.xml")
      xml = response(conn, 200)

      assert response_content_type(conn, :xml)
      assert xml =~ "<loc>https://bigshiftco.com/owner</loc>"
      assert xml =~ "<loc>https://bigshiftco.com/blog</loc>"
      refute xml =~ "how-much-doordash-charges"
      refute "/blog/how-much-doordash-charges" in UdoWeb.PageController.sitemap_paths()

      locs = Regex.scan(~r{<loc>([^<]+)</loc>}, xml, capture: :all_but_first) |> List.flatten()
      assert locs != [] and Enum.all?(locs, &String.starts_with?(&1, "https://bigshiftco.com/"))
    end

    # A broken link in the sitemap looks bad to Google.
    test "every sitemap URL opens a page" do
      for path <- UdoWeb.PageController.sitemap_paths() do
        assert get(build_conn(), path).status == 200, path
      end
    end

    # A priv/static/sitemap.xml would be served before the router and hide the real one.
    test "no static sitemap.xml file shadows the route" do
      refute "sitemap.xml" in UdoWeb.static_paths()
      refute File.exists?(Application.app_dir(:udo, "priv/static/sitemap.xml"))
    end
  end
end
