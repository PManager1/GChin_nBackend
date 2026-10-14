defmodule UdoWeb.HowItWorksLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "shows the design and skips the layout padding", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/howitworks")

    assert html =~ "You pay 0%."
    assert has_element?(view, "#how-page")
    assert has_element?(view, "#calc #cOrders")
    assert has_element?(view, ~s|#calc .tier[data-fee="0.25"]|, "25¢")
    assert has_element?(view, "#faq details", "Can I leave anytime?")
    assert has_element?(view, ~s|#start a[href="/owner"]|, "Check founding seats")
    assert has_element?(view, ~s|#start a[href="/contact"]|, "Talk to Jay")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, view, html} = live(conn, ~p"/howitworks")

    assert html =~ "Acme takes no commission."
    assert html =~ "Customers pay Acme by card."
    # The page JS reads the name from here for the text it builds.
    assert has_element?(view, ~s|#how-page[data-company="Acme"]|)
    refute has_element?(view, "#how-page", "BigShift")
  end

  test "restaurant count comes from the ten_restaurants Content variable", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/howitworks")
    assert html =~ "Five on one block can."
    assert html =~ "goes live when 10 restaurants join"

    {:ok, _} =
      SiteVariables.update(%{
        "content" => %{"0" => %{"name" => "ten_restaurants", "value" => "12"}}
      })

    {:ok, _view, html} = live(conn, ~p"/howitworks")
    assert html =~ "12 on one block can."
    assert html =~ "goes live when 12 restaurants join"
    assert html =~ "Your area goes live when 12 restaurants near each other join."
    assert html =~ "When 12 restaurants in your area have joined"
  end

  test "shows nothing unfinished or made up", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/howitworks")

    for fake <- [
          "To be decided",
          "6 of 10",
          "4 more restaurants",
          "/join/",
          "Design coming",
          "Ben&#39;s Pho House",
          "Who answers when a customer complains?"
        ] do
      refute html =~ fake, fake
    end

    assert html =~ "Coming soon. Ask Jay."
    assert html =~ "Your area goes live when 10 restaurants near each other join."
    assert has_element?(view, ~s|a[href="/owner#claim"]|, "Claim your seat")
  end
end
