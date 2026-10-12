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

  # The site footer (UdoWeb.Layouts.footer/1). Pages opt in with show_footer: true, so every
  # web page (not /admin) must be on one of these two lists: a new page fails the
  # "every page is on a list" test until someone decides whether it gets the footer.
  @with_footer ~w(/ /grocery /about /privacy /owner /contact /journey /storeclaim /howitworks)
  @without_footer ~w(/settings /profile /availability /orders /orders/:id /chat /gstore/:id
                     /gstore/:brand_id/category/:slug /store/:id /checkout /checkout/complete)

  test "every web page is on the footer list or the no-footer list" do
    pages =
      UdoWeb.Router
      |> Phoenix.Router.routes()
      |> Enum.filter(&(&1.plug == Phoenix.LiveView.Plug))
      |> Enum.map(& &1.path)
      |> Enum.reject(&(String.starts_with?(&1, "/admin") or String.starts_with?(&1, "/dev")))

    assert Enum.sort(pages) == Enum.sort(@with_footer ++ @without_footer)
  end

  test "the footer shows on every page on the footer list, not on checkout", %{conn: conn} do
    for path <- @with_footer do
      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, "footer.bs-footer a[href='/storeclaim']"), path
      # Links to pages that don't exist yet are commented out.
      refute has_element?(view, "footer.bs-footer a[href='/drive']"), path
    end

    {:ok, view, _html} = live(conn, ~p"/checkout")
    refute has_element?(view, "footer.bs-footer")
  end
end
