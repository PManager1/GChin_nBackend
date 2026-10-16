defmodule UdoWeb.OwnerLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    Udo.SiteVariables.clear_cache()
    Udo.Leads.reset_limits()

    on_exit(fn ->
      Udo.SiteVariables.clear_cache()
      Udo.Leads.reset_limits()
    end)
  end

  test "GET /owner shows the founding seats page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/owner")

    assert html =~ "Keep what you cook."
    assert html =~ "0% commission."
    assert html =~ "Check founding seats near you"
    assert has_element?(view, "#calc #cOrders")
    assert has_element?(view, ~s|#calc .tier[data-fee="0.25"]|, "25¢")
    assert html =~ "Claiming your seat is step one. Earning it is step two."
    assert html =~ "Would you rather pay 50¢ while the restaurant next door pays 0%?"
    assert html =~ "Real people, no gatekeepers"
    assert html =~ "posting how much they saved by making the shift to"
    assert html =~ "We&#39;re the underdog. So are you."
    assert html =~ "The chains got a discount. You got the bill."
    assert html =~ "as little as 11.6%"
    assert html =~ "Reported DoorDash terms for McDonald"
    # "Make the shift." jumps down to the claim form.
    assert has_element?(view, ~s|a[href="#claim"]|, "Make the shift.")
    assert has_element?(view, "section#claim")
    assert html =~ "The drivers already stand at your counter. Refer five."
    # The page JS runs as a hook on this wrapper.
    assert has_element?(view, ~s|#owner-page[phx-hook][phx-update="ignore"]|)
  end

  test "/owner zip lookup box takes US, Canada and Europe codes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner")

    assert has_element?(view, ~s|input#zip[maxlength="10"]|)
    refute has_element?(view, ~s|input#zip[inputmode="numeric"]|)
  end

  test "/owner uses the company name from site variables", %{conn: conn} do
    {:ok, _} = Udo.SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, view, html} = live(conn, ~p"/owner")

    assert html =~ "Acme is delivery built for independent restaurants."
    assert html =~ "Acme was started by a U.S. Army veteran"
    assert html =~ "Scan to drive with Acme."
    assert has_element?(view, ~s|#owner-page[data-company="Acme"]|)
  end

  test "/owner shows no made-up restaurants, counts, holds or invite links", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/owner")

    for fake <- ["Already joined", "Taqueria Barracas", "Ben&#39;s Pho House", "Capitol Hill · ",
                 "seats left", "48 hours", "/join/", "?ref="] do
      refute html =~ fake, fake
    end

    # Any US zip can claim, so no open-area list goes to the JS.
    refute has_element?(view, "#books")
    refute has_element?(view, "#owner-page[data-open-zips]")
  end

  test "/owner says where we start and that any US restaurant can claim", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner")

    assert has_element?(view, "#owner-area", "Starting in Washington, DC. Claim your restaurant anywhere in the US")
  end

  test "claim_seat saves the claim (no code, any US zip) and goes to /merchant to finish setup", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner?ref=jay-1")

    assert {:error, {:live_redirect, %{to: to}}} =
             render_hook(view, "claim_seat", %{
               "name" => "Ana Diaz",
               "restaurant" => "Pho House",
               "phone" => "202-555-0123",
               "street" => "412 H St NE",
               "zip" => "23423"
             })

    lead = Udo.Repo.get_by!(Udo.Lead, source: "seat_claim")
    assert %{"address" => "412 H St NE", "zip" => "23423", "page" => "/owner", "ref" => "JAY-1"} = lead.data
    refute Map.has_key?(lead.data, "ref_code")

    assert "/merchant?claim=" <> token = to
    assert Udo.Leads.claim_from_token(URI.decode_www_form(token)).id == lead.id
  end

  test "claim_seat with bad input answers with an error, saves nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner")

    render_hook(view, "claim_seat", %{"name" => "Al", "restaurant" => "Deli", "phone" => "2025550123", "street" => "1 Main St", "zip" => "606"})

    assert_reply(view, %{error: "Enter a 5-digit zip code."})
    refute Udo.Repo.get_by(Udo.Lead, source: "seat_claim")
  end

  test "join_waitlist saves a lead from any country", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner")

    render_hook(view, "join_waitlist", %{"email" => "chef@bistro.ca", "city" => "Toronto", "zip" => "M5V 2T6"})

    assert_reply(view, %{ok: true})
    assert %{name: "Toronto", email: "chef@bistro.ca"} = Udo.Repo.get_by!(Udo.Lead, source: "owner_waitlist")
  end

  test "GET /storeclaim moves permanently to /claimstore and keeps ?ref=", %{conn: conn} do
    assert conn |> get("/storeclaim") |> redirected_to(301) == "/claimstore"
    assert build_conn() |> get("/storeclaim?ref=ABC") |> redirected_to(301) == "/claimstore?ref=ABC"
  end

  test "web pages on old udonow.com move to bigshiftco.com; the API and app links don't" do
    conn = %{build_conn() | host: "udonow.com"} |> get("/owner?x=1")
    assert redirected_to(conn, 301) == "https://bigshiftco.com/owner?x=1"

    conn = %{build_conn() | host: "www.udonow.com"} |> get("/storeclaim")
    assert redirected_to(conn, 301) == "https://bigshiftco.com/storeclaim"

    conn = %{build_conn() | host: "udonow.com"} |> get("/.well-known/assetlinks.json")
    refute conn.status == 301
  end

  test "/owner logo goes to the home page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/owner")

    assert has_element?(view, ~s|#owner-page header a[href="/"] span.text-o-accentink|)
  end

  # full_bleed: true makes the app layout skip its padded wrapper, so the page color fills the screen.
  test "/owner skips the layout padding, /about keeps it", %{conn: conn} do
    {:ok, _view, owner_html} = live(conn, ~p"/owner")
    refute owner_html =~ "sm:py-8 lg:px-8"

    {:ok, _view, about_html} = live(conn, ~p"/about")
    assert about_html =~ "sm:py-8 lg:px-8"
  end

  # The site footers (UdoWeb.Layouts.footer/1 and simple_footer/1). Pages opt in with
  # show_footer: true (main) or :simple, so every web page (not /a) must be on one of these
  # lists: a new page fails the "every page is on a list" test until someone decides its footer.
  @with_footer ~w(/ /grocery /about /privacy /owner /contact /journey /how)
  @with_simple_footer ~w(/claimstore)
  @without_footer ~w(/settings /profile /availability /orders /orders/:id /chat /gstore/:id
                     /gstore/:brand_id/category/:slug /store/:id /checkout /checkout/complete)

  test "every web page is on a footer list or the no-footer list" do
    pages =
      UdoWeb.Router
      |> Phoenix.Router.routes()
      |> Enum.filter(&(&1.plug == Phoenix.LiveView.Plug))
      |> Enum.map(& &1.path)
      |> Enum.reject(&(&1 == "/a" or String.starts_with?(&1, "/a/") or String.starts_with?(&1, "/dev")))

    assert Enum.sort(pages) == Enum.sort(@with_footer ++ @with_simple_footer ++ @without_footer)
  end

  test "the main footer shows on every page on the footer list, not on checkout", %{conn: conn} do
    for path <- @with_footer do
      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, "footer.bs-footer a[href='/claimstore']"), path
      refute has_element?(view, "footer.bs-footer-simple"), path
      # Links to pages that don't exist yet are commented out.
      refute has_element?(view, "footer.bs-footer a[href='/drive']"), path
    end

    {:ok, view, _html} = live(conn, ~p"/checkout")
    refute has_element?(view, "footer.bs-footer")
    refute has_element?(view, "footer.bs-footer-simple")
  end

  # Pages with their own header bar set show_header: false, so the site header is skipped.
  @without_header ~w(/owner /contact /journey /claimstore /how)

  test "the site header is hidden on pages with their own header bar, shown elsewhere", %{conn: conn} do
    for path <- @without_header do
      {:ok, view, _html} = live(conn, path)
      refute has_element?(view, "#site-header"), path
    end

    {:ok, view, _html} = live(conn, ~p"/about")
    assert has_element?(view, "#site-header")
  end

  test "the simple footer shows on its pages instead of the main one", %{conn: conn} do
    for path <- @with_simple_footer do
      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, "footer.bs-footer-simple", "Washington, DC"), path
      refute has_element?(view, "footer.bs-footer"), path
    end
  end
end
