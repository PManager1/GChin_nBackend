defmodule UdoWeb.JourneyLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "shows the design and skips the layout padding", %{conn: conn} do
    html = conn |> get(~p"/journey") |> html_response(200)
    assert html =~ "From the driver"

    {:ok, view, html} = live(conn, ~p"/journey")
    assert has_element?(view, "#journey-page")
    refute html =~ "sm:py-8 lg:px-8"
  end

  test "shows all ten chapters, numbered", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/journey")

    assert html =~ "Driving Uber"
    assert html =~ "Founding seats are open"
    assert view |> element("#timeline li:nth-child(10)") |> render() =~ ">10</span>"
    refute has_element?(view, "#timeline li:nth-child(11)")
  end

  test "uses the company name from site variables", %{conn: conn} do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
    {:ok, _view, html} = live(conn, ~p"/journey")

    assert html =~ "building Acme"
    assert html =~ "The first version of Acme"
    refute html =~ "%{company}"
  end
end
