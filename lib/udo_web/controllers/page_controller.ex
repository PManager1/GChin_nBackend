defmodule UdoWeb.PageController do
  use UdoWeb, :controller

  defmodule Pages do
    @moduledoc """
    Reads the plain pages in priv/pages (blog articles, landing pages) for UdoWeb.PageController.
    The file's place is its URL: priv/pages/blog/foo.md → /blog/foo. Each file starts with:

        ---
        title: What DoorDash Really Costs a Restaurant
        description: One sentence for Google (meta description).
        date: 2026-10-20
        layout: article   (or bare: full width, the file brings its own sections)
        draft: true       (optional: localhost only, never on the live site or in the sitemap)
        ---

    .md files go through Earmark; .html files are used as they are (inline <script> works).
    """

    def files(dir), do: dir |> Path.join("**/*.{md,html}") |> Path.wildcard() |> Enum.sort()

    def load(dir, show_drafts?) do
      for file <- files(dir), page = read(dir, file), show_drafts? or not page.draft, into: %{} do
        {page.path, page}
      end
    end

    defp read(dir, file) do
      rel = Path.relative_to(file, dir)
      path = "/" <> Path.rootname(rel)

      unless path =~ ~r{\A(/[a-z0-9]+(-[a-z0-9]+)*)+\z},
        do: raise("priv/pages/#{rel}: use only small letters, numbers and - in the file name")

      {meta, body} = split(File.read!(file), rel)
      title = meta["title"] || raise "priv/pages/#{rel}: add a title: line between the --- lines"

      %{
        path: path,
        title: title,
        description: meta["description"],
        date: meta["date"] && Date.from_iso8601!(meta["date"]),
        layout: if(meta["layout"] == "bare", do: :bare, else: :article),
        draft: meta["draft"] == "true",
        blog: String.starts_with?(path, "/blog/"),
        html: if(Path.extname(file) == ".md", do: Earmark.as_html!(body), else: body)
      }
    end

    # "---\nkey: value\n---\nbody" → {%{"key" => "value"}, "body"}. A " # note" after a value is dropped.
    defp split(text, rel) do
      case Regex.run(~r/\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*(?:\r?\n(.*))?\z/s, text) do
        [_, head | body] ->
          meta =
            for line <- String.split(head, ~r/\r?\n/),
                [key, value] <- [String.split(line, ":", parts: 2)],
                into: %{},
                do:
                  {String.trim(key), value |> String.replace(~r/\s+#\s.*\z/, "") |> String.trim()}

          {meta, List.first(body) || ""}

        nil ->
          raise "priv/pages/#{rel}: start the file with --- lines (title, description, date)"
      end
    end
  end

  # Read once when the app compiles, then kept in memory. Editing a file recompiles this
  # module (@external_resource); adding or removing one does too (__mix_recompile__?/0).
  @pages_dir Path.expand("../../../priv/pages", __DIR__)
  for file <- Pages.files(@pages_dir),
      do: Module.put_attribute(__MODULE__, :external_resource, file)

  @pages_files_hash :erlang.md5(Enum.join(Pages.files(@pages_dir)))
  # Drafts show on localhost and in tests, never on the live site.
  @pages Pages.load(@pages_dir, Mix.env() != :prod)

  def __mix_recompile__?, do: :erlang.md5(Enum.join(Pages.files(@pages_dir))) != @pages_files_hash

  # Public pages that are always in the sitemap, besides /blog and the priv/pages files.
  # Only real, indexable pages (robots.txt keeps /journey, /grocery and the store pages out).
  @sitemap_paths ~w(/ /about /owner /how /contact /claimstore /influencer /merchant-terms
                    /legal/privacy-policy /legal/terms-of-service /legal/trademarks /blog)

  @doc "URLs of the priv/pages files. The router adds one route per URL."
  def page_paths, do: Map.keys(@pages)

  @doc "Every URL in /sitemap.xml (drafts never)."
  def sitemap_paths, do: @sitemap_paths ++ for({path, p} <- @pages, not p.draft, do: path)

  def home(conn, _params) do
    render(conn, :home)
  end

  # GET /blog/... and the landing pages: one priv/pages file, with the real header and footer.
  # Plain controller page (no LiveView), so it shows complete in the first HTML.
  def static_page(conn, _params) do
    page = Map.fetch!(@pages, "/" <> Enum.join(conn.path_info, "/"))

    render(conn, :static_page,
      page: page,
      content: Phoenix.HTML.raw(page.html),
      page_title: page.title,
      title_suffix: " | " <> Udo.SiteVariables.company_name(),
      meta_description: page.description,
      canonical_url: public_url() <> page.path,
      noindex: page.draft
    )
  end

  # GET /blog: the articles in priv/pages/blog, newest first.
  def blog_index(conn, _params) do
    posts =
      @pages
      |> Map.values()
      |> Enum.filter(& &1.blog)
      |> Enum.sort_by(&(&1.date || ~D[0000-01-01]), {:desc, Date})

    company = Udo.SiteVariables.company_name()

    render(conn, :blog_index,
      posts: posts,
      page_title: "Blog",
      title_suffix: " | " <> company,
      meta_description:
        "What delivery apps really cost restaurants, and how #{company} keeps it fair.",
      canonical_url: public_url() <> "/blog"
    )
  end

  # GET /sitemap.xml for Google. Links always use the live address (config :udo, :public_url),
  # never this server's own host, so a staging server never points Google at itself.
  def sitemap(conn, _params) do
    dates = for {path, p} <- @pages, p.date, into: %{}, do: {path, p.date}

    urls =
      for path <- sitemap_paths() do
        lastmod = if d = dates[path], do: "<lastmod>#{Date.to_iso8601(d)}</lastmod>", else: ""
        "  <url><loc>#{public_url()}#{path}</loc>#{lastmod}</url>\n"
      end

    conn
    |> put_resp_content_type("application/xml")
    |> send_resp(200, """
    <?xml version="1.0" encoding="UTF-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    #{urls}</urlset>
    """)
  end

  defp public_url, do: Application.fetch_env!(:udo, :public_url)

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
    merchant_pdf(conn, fn m ->
      {"driver-card-#{m.code}.pdf", UdoWeb.MerchantLive.card_pdf(m.store.name, m.code)}
    end)
  end

  # GET /merchant/slips.pdf: 8 order-direct bag slips (UdoWeb.MerchantLive.slips_pdf/2) with the
  # company name from site variables. Same store and same lock as the driver card.
  def merchant_slips(conn, _params) do
    merchant_pdf(conn, fn m ->
      {"order-direct-slips-#{m.code}.pdf",
       UdoWeb.MerchantLive.slips_pdf(m.store.name, Udo.SiteVariables.company_name())}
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
