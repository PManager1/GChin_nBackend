defmodule UdoWeb.LegalController do
  @moduledoc """
  The /legal pages: a menu on the left, one section on the right. A plain controller page
  (no LiveView): each section has its own URL, so refresh and Back/Forward just work.

  The text lives in priv/legal/<slug>.md and is turned into HTML here at compile time.
  To add a section: one entry in @sections plus one priv/legal/<slug>.md file.
  """
  use UdoWeb, :controller

  @sections [
    %{slug: "privacy-policy", title: "Privacy Policy"},
    %{slug: "terms-of-service", title: "Terms of Service"},
    %{slug: "trademarks", title: "Trademarks"}
  ]

  @default_slug "privacy-policy"

  # Markdown → HTML once, when the app compiles. Editing a .md file recompiles this module.
  @html (for %{slug: slug} <- @sections, into: %{} do
           path = Path.join([__DIR__, "../../../../priv/legal", slug <> ".md"]) |> Path.expand()
           @external_resource path
           {slug, path |> File.read!() |> Earmark.as_html!()}
         end)

  # GET /legal: start on the first section.
  def index(conn, _params), do: redirect(conn, to: ~p"/legal/#{@default_slug}")

  # GET /privacy: the old privacy page. Permanent (301), so search engines move too.
  def old_privacy(conn, _params) do
    conn
    |> put_status(:moved_permanently)
    |> redirect(to: ~p"/legal/privacy-policy")
  end

  # GET /legal/:section. An unknown section goes back to the first one.
  def show(conn, %{"section" => slug}) do
    case Enum.find(@sections, &(&1.slug == slug)) do
      nil ->
        redirect(conn, to: ~p"/legal/#{@default_slug}")

      section ->
        # Root layout only: the app layout's header is a live component, which needs LiveView.
        render(conn, :show,
          sections: @sections,
          section: section,
          content: Phoenix.HTML.raw(@html[slug]),
          page_title: "#{section.title} | Legal"
        )
    end
  end
end
