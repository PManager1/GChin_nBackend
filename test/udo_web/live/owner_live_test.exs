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
    # The old zip lookup is gone (its leftover JS broke the whole page script).
    refute has_element?(view, "#lookup")
    assert has_element?(view, ~s|a[href="/claimstore"]|, "Join BigShift")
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
    # Typed, not picked: the zip comes from Google's lookup of the typed address.
    Udo.ZoneFixtures.stub_google(%{"geocode" => fn _ -> Udo.ZoneFixtures.geocode_body({38.9, -76.99}, "Washington", "23423") end})
    {:ok, view, _html} = live(conn, ~p"/owner?ref=jay-1")

    render_hook(view, "claim_seat", %{
      "name" => "Ana Diaz",
      "restaurant" => "Pho House",
      "phone" => "202-555-0123",
      "street" => "412 H St NE"
    })

    # The reply carries the link (the page goes there itself), so the browser gets ok: true.
    assert_reply(view, %{ok: true, to: to})

    lead = Udo.Repo.get_by!(Udo.Lead, source: "seat_claim")
    assert %{"address" => "412 H St NE", "zip" => "23423", "page" => "/owner", "ref" => "JAY-1"} = lead.data
    refute Map.has_key?(lead.data, "ref_code")

    assert "/merchant?claim=" <> token = to
    assert Udo.Leads.claim_from_token(URI.decode_www_form(token)).id == lead.id
  end

  test "claim_seat with an address Google can't find asks for a pick from the list, saves nothing", %{conn: conn} do
    Udo.ZoneFixtures.stub_google()
    {:ok, view, _html} = live(conn, ~p"/owner")

    render_hook(view, "claim_seat", %{"name" => "Al", "restaurant" => "Deli", "phone" => "2025550123", "street" => "1 Main St"})

    assert_reply(view, %{error: "We couldn't find that address. Pick it from the list as you type."})
    refute Udo.Repo.get_by(Udo.Lead, source: "seat_claim")
  end

  describe "street address suggestions (Google, from the server)" do
    import Udo.ZoneFixtures, only: [stub_google: 0, stub_google: 1]

    test "under 3 letters asks Google nothing; then the list comes back", %{conn: conn} do
      stub_google()
      {:ok, view, _html} = live(conn, ~p"/owner")

      render_hook(view, "addr_search", %{"q" => "16"})
      assert_reply(view, %{suggestions: []})
      refute_received {:google_called, "autocomplete", _}

      render_hook(view, "addr_search", %{"q" => "1600 Penn"})
      assert_reply(view, %{suggestions: [%{place_id: "dc", description: "1600 Pennsylvania Ave NW, Washington, DC"} | _]})
      assert_received {:google_called, "autocomplete", %{"input" => "1600 Penn"}}
    end

    test "a pick fills the address; its zip and map point are saved with the claim", %{conn: conn} do
      stub_google()
      {:ok, view, _html} = live(conn, ~p"/owner")

      render_hook(view, "addr_pick", %{"place_id" => "dc", "label" => "1600 Pennsylvania Ave NW, Washington, DC"})
      assert_reply(view, %{address: address})

      render_hook(view, "claim_seat", %{
        "name" => "Ana Diaz",
        "restaurant" => "Pho House",
        "phone" => "202-555-0123",
        "street" => address
      })

      assert_reply(view, %{ok: true})

      lead = Udo.Repo.get_by!(Udo.Lead, source: "seat_claim")
      assert %{"zip" => "20500", "city" => "Washington", "place_id" => "dc", "lat" => lat} = lead.data
      assert is_float(lat)
    end

    test "typing again after a pick drops the old map point", %{conn: conn} do
      stub_google()
      {:ok, view, _html} = live(conn, ~p"/owner")

      render_hook(view, "addr_pick", %{"place_id" => "dc", "label" => "1600 Pennsylvania Ave NW, Washington, DC"})
      render_hook(view, "addr_search", %{"q" => "412 H St NE"})

      # "412 H St NE" isn't in the Google stub, so the claim needs a zip and is refused.
      render_hook(view, "claim_seat", %{
        "name" => "Ana Diaz",
        "restaurant" => "Pho House",
        "phone" => "202-555-0123",
        "street" => "412 H St NE"
      })

      assert_reply(view, %{error: "We couldn't find that address. Pick it from the list as you type."})
      refute Udo.Repo.get_by(Udo.Lead, source: "seat_claim")
    end

    test "Google down: the pick still fills the typed label", %{conn: conn} do
      stub_google(%{"details" => fn _ -> :timeout end})
      {:ok, view, _html} = live(conn, ~p"/owner")

      render_hook(view, "addr_pick", %{"place_id" => "dc", "label" => "1600 Pennsylvania Ave NW, Washington, DC"})
      assert_reply(view, %{address: "1600 Pennsylvania Ave NW, Washington, DC"})
    end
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
  @with_footer ~w(/ /grocery /about /owner /influencer /contact /journey /how)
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
  @without_header ~w(/owner /influencer /contact /journey /claimstore /how)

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

  # Flicker on reload: the .OwnerPage hook only runs after the socket connects, so the calculator,
  # sample QR and claim form must already be in the first HTML, with the exact text calc() writes.
  test "/owner draws the calculator, QR and claim form in the first HTML", %{conn: conn} do
    html = conn |> get(~p"/owner") |> html_response(200)
    {:ok, view, _html} = live(conn, ~p"/owner")

    # Expected text = what calc() in the hook writes for the defaults (100/day, $30, 30%), run once in node.
    for {id, text} <- [
          {"rOrders", "3,042 orders × $30.00"},
          {"rSales", "$91,250"},
          {"rRate", "30%"},
          {"rBig", "−$27,375"},
          {"rFee", "$0"},
          {"rCard", "−$3,559"},
          {"rMonth", "$23,816"},
          {"rYear", "$285,795"},
          {"r5", "$1,428,975"}
        ] do
      assert view |> element("##{id}") |> render() =~ ~r/>\s*#{Regex.escape(text)}\s*</, id
    end

    assert view |> element("#rWait") |> render() =~
             ~s(Every month you wait costs you about <span class="text-o-accentink">$23,816</span>. Don&#39;t wait.)

    assert view |> element("#rBad") |> render() =~
             ~s{Even if <strong>1 in 100</strong> orders goes wrong and you pay for it (30 × $30.00), you still keep <strong class="text-o-accentink">$22,916</strong> more a month.}

    assert html =~ ~s(id="cRateOut">30%</span>)
    assert has_element?(view, ~s|#cOrders[value="100"]|)
    assert has_element?(view, "#flow form#f0 #cName")
    assert has_element?(view, "#flow #cStreet[role=combobox]")
    assert has_element?(view, ~s|#owner-page svg[viewBox="0 0 25 25"]|)
    refute html =~ "<canvas"
  end

  # Same cells the old canvas code drew (count, sum of i * n + j, first six), from node.
  test "sample_qr matches the old canvas pattern on /owner and /how" do
    for {n, seed, fill, count, sum, first} <- [
          {25, 7, 0.52, 179, 61930, [9, 15, 16, 35, 36, 40]},
          {21, 11, 0.5, 128, 32704, [8, 9, 29, 32, 50, 51]}
        ] do
      cells = UdoWeb.OwnerLive.qr_cells(n, seed, fill)
      assert {length(cells), Enum.sum(cells), Enum.take(cells, 6)} == {count, sum, first}
    end
  end

  # Fonts load once, early, from root.html.heex. Per-page font links load late and make text jump.
  test "public pages load fonts only from the root layout", %{conn: conn} do
    for path <- ~w(/ /about /owner /merchant /drive /contact /journey /claimstore /merchant-terms /how /legal) do
      html = conn |> get(path) |> html_response(200)
      assert length(String.split(html, "fonts.googleapis.com/css2")) == 2, path
      refute html =~ "@import url(", path
    end
  end
end
