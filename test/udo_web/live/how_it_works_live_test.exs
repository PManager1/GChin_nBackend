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
    {:ok, view, html} = live(conn, ~p"/howworks")

    assert html =~ "You pay $1."
    assert has_element?(view, "#how-page")
    assert has_element?(view, "#calc #cOrders")
    assert has_element?(view, "#faq details", "Can I leave anytime?")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, _view, html} = live(conn, ~p"/howworks")

    assert html =~ "Acme charges a flat fee instead."
    assert html =~ "Acme fee"
  end
end
