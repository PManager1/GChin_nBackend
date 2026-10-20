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
    alias UdoWeb.PageController.Pages

    # The real files, so renaming or editing an article never breaks these tests.
    defp real_pages, do: Pages.load(Path.expand("priv/pages"), true) |> Map.values()
    defp blog_posts, do: Enum.filter(real_pages(), &(&1.blog and not &1.draft))
    defp esc(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    test "every page is a plain page with its own title, description, header and the real footer" do
      assert real_pages() != []

      for page <- real_pages() do
        html = html_response(get(build_conn(), page.path), 200)

        assert html =~ esc(page.title) <> " | ", page.path

        if page.description,
          do: assert(html =~ ~s(name="description" content="#{esc(page.description)}"))

        assert html =~ ~s(rel="canonical" href="https://bigshiftco.com#{page.path}")
        assert html =~ page.html
        # The real site footer (UdoWeb.Layouts.footer/1) is in the first HTML, not loaded later.
        assert html =~ ~s(class="bs-footer")
        assert html =~ ~s(href="/claimstore" class="bs-btn bs-btn-primary")
        assert html =~ ~s(href="/blog">Blog</a>)
        refute html =~ "data-phx-main"
        # Drafts stay out of Google.
        assert html =~ ~s(name="robots" content="noindex") == page.draft
      end
    end

    test "every page URL is served by the page controller (no other route hides it)" do
      assert UdoWeb.PageController.page_paths() != []

      for path <- UdoWeb.PageController.page_paths() do
        assert %{plug: UdoWeb.PageController, plug_opts: :static_page} =
                 Phoenix.Router.route_info(UdoWeb.Router, "GET", path, "bigshiftco.com"),
               path
      end
    end

    test "/blog lists every article with title, date and description", %{conn: conn} do
      html = html_response(get(conn, ~p"/blog"), 200)

      for post <- blog_posts() do
        assert html =~ ~s(href="#{post.path}")
        assert html =~ esc(post.title)
        if post.date, do: assert(html =~ Calendar.strftime(post.date, "%B %-d, %Y"))
      end

      assert html =~ ~s(rel="canonical" href="https://bigshiftco.com/blog")
      assert html =~ ~s(class="bs-footer")
    end

    test "sitemap.xml lists the public pages and every blog article, with the live address", %{
      conn: conn
    } do
      conn = get(conn, "/sitemap.xml")
      xml = response(conn, 200)

      assert response_content_type(conn, :xml)
      assert xml =~ "<loc>https://bigshiftco.com/owner</loc>"
      assert xml =~ "<loc>https://bigshiftco.com/blog</loc>"

      for post <- blog_posts() do
        assert xml =~ "<loc>https://bigshiftco.com#{post.path}</loc>"
      end

      for page <- real_pages(), page.draft do
        refute page.path in UdoWeb.PageController.sitemap_paths()
      end

      locs = Regex.scan(~r{<loc>([^<]+)</loc>}, xml, capture: :all_but_first) |> List.flatten()
      assert locs != [] and Enum.all?(locs, &String.starts_with?(&1, "https://bigshiftco.com/"))
    end

    test "reading files: front matter, markdown, drafts and bad files" do
      dir = Path.join(System.tmp_dir!(), "udo-pages-#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(dir, "blog"))
      on_exit(fn -> File.rm_rf!(dir) end)

      File.write!(Path.join(dir, "blog/live-post.md"), """
      ---
      title: Live post
      description: Short.   # a note
      date: 2026-10-20
      ---
      ## Hello
      """)

      File.write!(
        Path.join(dir, "landing.html"),
        "---\ntitle: Landing\nlayout: bare\ndraft: true\n---\n<p>Hi</p>\n"
      )

      pages = Pages.load(dir, true)
      post = pages["/blog/live-post"]

      assert %{
               title: "Live post",
               description: "Short.",
               date: ~D[2026-10-20],
               blog: true,
               draft: false
             } = post

      assert post.html =~ ~r{<h2>\s*Hello\s*</h2>}
      assert %{layout: :bare, draft: true, blog: false, html: "<p>Hi</p>\n"} = pages["/landing"]

      # Live site: drafts are dropped.
      assert Map.keys(Pages.load(dir, false)) == ["/blog/live-post"]

      File.write!(Path.join(dir, "no-title.md"), "---\ndescription: x\n---\nHi\n")
      assert_raise RuntimeError, ~r/add a title/, fn -> Pages.load(dir, true) end
      File.rm!(Path.join(dir, "no-title.md"))

      File.write!(Path.join(dir, "Bad-Name?.md"), "---\ntitle: x\n---\n")
      assert_raise RuntimeError, ~r/small letters/, fn -> Pages.load(dir, true) end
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
