defmodule UdoWeb.OwnerLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "GET /owner shows the founding seats page", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/owner")

    assert html =~ "Keep what you cook."
    assert html =~ "Check founding seats near you"
    # The page JS runs as a hook on this wrapper.
    assert has_element?(view, ~s|#owner-page[phx-hook][phx-update="ignore"]|)
  end

  # full_bleed: true makes the app layout skip its padded wrapper, so the page color fills the screen.
  test "/owner skips the layout padding, /about keeps it", %{conn: conn} do
    {:ok, _view, owner_html} = live(conn, ~p"/owner")
    refute owner_html =~ "sm:py-8 lg:px-8"

    {:ok, _view, about_html} = live(conn, ~p"/about")
    assert about_html =~ "sm:py-8 lg:px-8"
  end
end
