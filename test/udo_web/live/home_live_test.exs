defmodule UdoWeb.HomeLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    Udo.Leads.reset_limits()

    on_exit(fn ->
      SiteVariables.clear_cache()
      Udo.Leads.reset_limits()
    end)
  end

  test "GET / shows the new home design under the site header", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "0% commission. $1 flat."
    assert html =~ "The chains got a discount. You got the bill."
    # The car animation runs as a hook on the phone mockup only, so the rest can update.
    assert has_element?(view, ~s|#track-phone[phx-hook][phx-update="ignore"]|)
    refute has_element?(view, ~s|#home-page[phx-update="ignore"]|)
    assert has_element?(view, "#home-page #faq details", "Do you take catering orders?")
    assert has_element?(view, "#site-header")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "restaurant buttons go to /owner, Talk to Jay goes to /contact", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, ~s|#home-page a[href="/owner"]|, "I own a restaurant")
    assert has_element?(view, ~s|#home-page a[href="/owner"]|, "See founding seats")
    assert has_element?(view, ~s|#home-page a[href="/contact"]|, "Talk to Jay")
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "Acme is food delivery for independent restaurants."
    refute has_element?(view, "#home-page", "BigShift")
  end

  test "kitchen mockup and Facebook share use the Website Address from site settings", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"site_domain" => "bigshiftco.com"})
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "bigshiftco.com/kitchen"

    assert has_element?(
             view,
             ~s|a[href="https://www.facebook.com/sharer/sharer.php?u=https%3A%2F%2Fbigshiftco.com"]|
           )

    refute html =~ "udonow"
  end

  test "\"Five can.\" uses the ten_restaurants Content variable", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ "keep a driver busy. Five can."

    {:ok, _} =
      SiteVariables.update(%{"content" => %{"0" => %{"name" => "ten_restaurants", "value" => "10"}}})

    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ "keep a driver busy. 10 can."
  end

  test "the rally eyebrow uses the ten_restaurants Content variable", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#rally .eyebrow", "Wanted: one owner per five restaurants")

    {:ok, _} =
      SiteVariables.update(%{"content" => %{"0" => %{"name" => "ten_restaurants", "value" => "10"}}})

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#rally .eyebrow", "Wanted: one owner per 10 restaurants")
  end

  test "the footer uses the company name and contact email from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "FastCart", "contact_email" => "help@fastcart.com"})
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "footer .bs-logo .bs-logo-first", "Fast")
    assert has_element?(view, "footer .bs-logo", "Cart")
    assert has_element?(view, "footer a[href='/about']", "Why FastCart exists")
    assert has_element?(view, "footer .bs-bottom", "#{Date.utc_today().year} FastCart.")
    assert has_element?(view, "footer .bs-contact", "help@fastcart.com")
    refute has_element?(view, "footer", "BigShift")
  end

  test "the footer hides the email line when no contact email is set", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "footer .bs-contact", "Washington, DC")
    refute has_element?(view, "footer .bs-contact span")
  end

  describe "Make the shift: request a restaurant" do
    test "the section shows, and the button opens the form", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#shift", "Pay the driver.")
      refute has_element?(view, "#request-form")

      assert has_element?(view, "#owner-script", "Zero commission.")
      assert render(view) =~ "stop paying up to 30% to the apps"

      view |> element("#request-link", "Rather we reach out?") |> render_click()
      assert has_element?(view, "#request-form")
    end

    test "a good request is saved and thanks the customer", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      render_click(view, "open_request")

      view
      |> form("#request-form", request: %{restaurant: "Ben's Pho", zip: "20003", contact: ""})
      |> render_submit()

      assert has_element?(view, "#request-thanks", "Thanks!")
      assert [%{source: "restaurant_request", name: "Ben's Pho"}] = Udo.Repo.all(Udo.Lead)
    end

    test "bad input shows a message and saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      render_click(view, "open_request")

      view
      |> form("#request-form", request: %{restaurant: "Ben's Pho", zip: "12"})
      |> render_submit()

      assert has_element?(view, "#request-error", "Enter a 5-digit zip code.")
      assert Udo.Repo.all(Udo.Lead) == []
    end

    test "a filled honeypot looks sent but saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      render_click(view, "open_request")

      render_submit(view, "request_restaurant", %{
        "request" => %{"restaurant" => "Spam", "zip" => "20003", "website" => "http://x"}
      })

      assert has_element?(view, "#request-thanks")
      assert Udo.Repo.all(Udo.Lead) == []
    end
  end

  test "Why goes Restaurants, Customers, Drivers, and both tip lines show", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    [restaurants, customers, drivers] =
      for label <- ["01 · Restaurants", "02 · Customers", "03 · Drivers"] do
        {at, _} = :binary.match(html, label)
        at
      end

    assert restaurants < customers and customers < drivers
    assert has_element?(view, "#why-drivers", "No billionaire middleman. More left for your tip.")
    assert has_element?(view, "#shift", "No markups means more left for the tip.")
    assert html =~ "posting how much they saved by making the shift to"
  end

  test "one share post, with the company name, site address and a pre-filled X link", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, view, _html} = live(conn, ~p"/")
    host = UdoWeb.Endpoint.host()

    assert has_element?(view, ~s|#share-post-1[phx-hook][data-text*="#{host}"]|)
    refute has_element?(view, "#share-post-2")
    assert has_element?(view, "#share-post-1 textarea[data-text-input]", "Acme charges $1 flat.")

    x_text = URI.encode_query(%{"text" => "Tired of paying $5 service fees? Acme charges $1 flat. Same food, no markups. #{host} #MakeTheShift"})
    assert has_element?(view, ~s|#share-post-1 a[href="https://twitter.com/intent/tweet?#{x_text}"]|)
  end
end
