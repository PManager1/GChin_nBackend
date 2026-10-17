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
    {:ok, view, html} = live(conn, ~p"/how")

    assert html =~ "You pay 0%."
    assert has_element?(view, "#how-page")
    refute has_element?(view, "#calc")
    assert has_element?(view, "#faq details", "Can I leave anytime?")
    assert has_element?(view, ~s|#start a[href="/owner"]|, "Check founding seats")
    assert has_element?(view, ~s|#start a[href="/contact"]|, "Talk to Jay")
    refute html =~ "sm:py-8 lg:px-8"
  end

  # Flicker on reload: the example and the sample QR used to be filled by JS after the socket connected.
  test "example and sample QR are in the first HTML", %{conn: conn} do
    html = conn |> get(~p"/how") |> html_response(200)

    assert html =~
             ~s{A 30% app takes about <strong>$900</strong>. BigShift takes <strong>$0</strong>. Even if one order goes wrong and you cover the full $30, you still save about <strong class="text-o-accentink">$870</strong> that month.}

    assert html =~ ~s(viewBox="0 0 21 21")
    refute html =~ "<canvas"
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, view, html} = live(conn, ~p"/how")

    assert html =~ "Acme takes no commission."
    assert html =~ "Customers pay Acme by card."
    # The "goes wrong" example is in the first HTML (no page JS), with the company name.
    assert has_element?(view, "#badExample", "Acme takes $0.")
    refute has_element?(view, "#how-page", "BigShift")
  end

  test "restaurant count comes from the ten_restaurants Content variable", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/how")
    assert html =~ "Five on one block can."
    assert html =~ "goes live when 10 restaurants join"

    {:ok, _} =
      SiteVariables.update(%{
        "content" => %{"0" => %{"name" => "ten_restaurants", "value" => "12"}}
      })

    {:ok, _view, html} = live(conn, ~p"/how")
    assert html =~ "12 on one block can."
    assert html =~ "goes live when 12 restaurants join"
    assert html =~ "Your area goes live when 12 restaurants near each other join."
    assert html =~ "When 12 restaurants in your area have joined"
  end

  test "shows nothing unfinished or made up", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/how")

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
