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
end
