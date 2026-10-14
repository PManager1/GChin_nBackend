defmodule UdoWeb.OwnerLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    Udo.SiteVariables.clear_cache()
    on_exit(&Udo.SiteVariables.clear_cache/0)
  end

  test "GET /owner shows the founding seats page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/owner")

    assert html =~ "Keep what you cook."
    assert html =~ "0% commission."
    assert html =~ "Check founding seats near you"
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
  @with_footer ~w(/ /grocery /about /privacy /owner /contact /journey /howitworks)
  @with_simple_footer ~w(/storeclaim)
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
      assert has_element?(view, "footer.bs-footer a[href='/storeclaim']"), path
      refute has_element?(view, "footer.bs-footer-simple"), path
      # Links to pages that don't exist yet are commented out.
      refute has_element?(view, "footer.bs-footer a[href='/drive']"), path
    end

    {:ok, view, _html} = live(conn, ~p"/checkout")
    refute has_element?(view, "footer.bs-footer")
    refute has_element?(view, "footer.bs-footer-simple")
  end

  # Pages with their own header bar set show_header: false, so the site header is skipped.
  @without_header ~w(/owner /contact /journey /storeclaim /howitworks)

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
