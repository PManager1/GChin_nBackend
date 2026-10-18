defmodule UdoWeb.InfluencerLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Udo.{Lead, Repo, SiteVariables}
  alias UdoWeb.InfluencerLive

  setup do
    SiteVariables.clear_cache()
    Udo.Leads.reset_limits()
    Udo.Mailer.reset_limits()

    on_exit(fn ->
      SiteVariables.clear_cache()
      Udo.Leads.reset_limits()
      Udo.Mailer.reset_limits()
    end)
  end

  defp set_content(pairs) do
    rows = pairs |> Enum.with_index() |> Map.new(fn {{k, v}, i} -> {"#{i}", %{"name" => k, "value" => v}} end)
    {:ok, _} = SiteVariables.update(%{"content" => rows})
  end

  test "GET /influencer shows the pitch, an Apply link to the form and the footer note", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/influencer")

    assert html =~ "Help restaurants keep what they earn."
    assert html =~ "For food creators and partners"
    assert has_element?(view, ~s|#influencer-page header a[href="#apply"]|, "Apply")
    assert has_element?(view, "section#apply #apply-form")
    assert has_element?(view, ~s|a[href="/owner#calc"]|)
    assert has_element?(view, "#faq details", "How do you know a restaurant came from me?")
    assert html =~ "Nothing is guaranteed."
  end

  test "the page tells search engines not to list it; /owner doesn't", %{conn: conn} do
    assert html_response(get(conn, ~p"/influencer"), 200) =~ ~s|<meta name="robots" content="noindex">|
    refute html_response(get(build_conn(), ~p"/owner"), 200) =~ ~s|name="robots"|
  end

  test "no video ID yet: a same-size 'coming soon' card, no player", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/influencer")

    assert has_element?(view, "#video .aspect-video #video-soon", "Video coming soon")
    refute has_element?(view, "#video-player")
  end

  test "with a video ID: a lazy Vimeo player with captions, view stats kept on", %{conn: conn} do
    set_content(%{"influencer_vimeo_id" => "123456789"})
    {:ok, view, _html} = live(conn, ~p"/influencer")

    assert has_element?(view, ~s|#video .aspect-video iframe#video-player[loading="lazy"][src="https://player.vimeo.com/video/123456789?texttrack=en"]|)
    refute has_element?(view, "#video-soon")
  end

  test "vimeo_src/1 takes an ID, a private hash or a link, and nothing else" do
    assert InfluencerLive.vimeo_src("123456789") == "https://player.vimeo.com/video/123456789?texttrack=en"
    assert InfluencerLive.vimeo_src(" 123456789/abc123 ") == "https://player.vimeo.com/video/123456789?h=abc123&texttrack=en"
    assert InfluencerLive.vimeo_src("https://vimeo.com/123456789/abc123") == "https://player.vimeo.com/video/123456789?h=abc123&texttrack=en"
    assert InfluencerLive.vimeo_src("https://player.vimeo.com/video/123456789?h=abc123") == "https://player.vimeo.com/video/123456789?h=abc123&texttrack=en"

    for bad <- [nil, "", "abc", "123\"><script>", "https://evil.com/123456789"] do
      assert InfluencerLive.vimeo_src(bad) == nil, inspect(bad)
    end

    refute InfluencerLive.vimeo_src("123456789") =~ "dnt"
  end

  test "the earn card adds the cap only once it is set", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/influencer")
    assert has_element?(view, "#offer-earn", "75¢")
    refute render(element(view, "#offer-earn")) =~ "until you've earned"

    set_content(%{"influencer_cap" => "$500"})
    {:ok, view, _html} = live(conn, ~p"/influencer")
    assert render(element(view, "#offer-earn")) =~ "until you've earned $500"
  end

  test "no placeholders reach the page", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/influencer")

    refute html =~ "TOTAL AMOUNT"
    refute html =~ "[contact email]"
    refute Regex.match?(~r/\[[A-Z ]{3,}\]/, html)
  end

  test "the founder email shows only when it is set", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/influencer")
    refute has_element?(view, ~s|a[href^="mailto:"]|)

    {:ok, _} = SiteVariables.update(%{"contact_email" => "jay@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/influencer")
    assert has_element?(view, ~s|a[href="mailto:jay@acme.com"]|)
  end

  @apply %{
    "name" => "Ana Ruiz",
    "email" => "ana@eats.com",
    "handles" => "@anaeats",
    "city" => "Washington",
    "knows_owners" => "",
    "website" => ""
  }

  test "applying saves a lead, emails Jay and says thanks", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"notify_email" => "jay@acme.com"})
    {:ok, view, _html} = live(conn, ~p"/influencer")

    view |> form("#apply-form", creator: @apply) |> render_submit()

    assert has_element?(view, "#apply-thanks", "Thanks, Jay will email you.")
    refute has_element?(view, "#apply-form")

    lead = Repo.get_by!(Lead, source: "creator_apply")
    assert %{kind: "other", name: "Ana Ruiz", email: "ana@eats.com"} = lead
    assert lead.data == %{"handles" => "@anaeats", "city" => "Washington", "page" => "/influencer"}
    assert_email_sent(subject: "Creator application: Ana Ruiz")
  end

  test "a bad email shows an error, keeps what was typed and saves nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/influencer")

    view |> form("#apply-form", creator: %{@apply | "email" => "nope"}) |> render_submit()

    assert has_element?(view, "#apply-error", "Enter a valid email.")
    assert has_element?(view, ~s|#creator-handles[value="@anaeats"]|)
    refute Repo.get_by(Lead, source: "creator_apply")
  end

  test "the honeypot box is off screen; a bot that fills it is thanked, nothing saved or sent", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/influencer")
    assert has_element?(view, ~s|.hp[aria-hidden="true"] #creator-website[tabindex="-1"]|)

    view |> form("#apply-form", creator: %{@apply | "website" => "http://spam.example"}) |> render_submit()

    assert has_element?(view, "#apply-thanks")
    refute Repo.get_by(Lead, source: "creator_apply")
    assert_no_email_sent()
  end
end
