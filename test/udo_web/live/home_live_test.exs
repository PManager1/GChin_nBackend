defmodule UdoWeb.HomeLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "GET / shows the new home design under the site header", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "We take $1."
    # The car animation runs as a hook on this wrapper.
    assert has_element?(view, ~s|#home-page[phx-hook][phx-update="ignore"]|)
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
end
