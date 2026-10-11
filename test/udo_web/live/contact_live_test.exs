defmodule UdoWeb.ContactLiveTest do
  # Not async: Udo.SiteVariables keeps one in-memory copy for everyone.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Udo.SiteVariables

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "shows placeholders first, then the phone and email", %{conn: conn} do
    {:ok, _} =
      SiteVariables.update(%{
        "contact_phone" => "(555) 123-4567",
        "contact_email" => "help@acme.com"
      })

    # First HTML the browser gets: the page, with grey placeholders.
    html = conn |> get(~p"/contact") |> html_response(200)
    assert html =~ "contact-loading"
    refute html =~ "help@acme.com"

    {:ok, view, _html} = live(conn, ~p"/contact")
    html = render_async(view)

    assert html =~ ~s|href="tel:5551234567"|
    assert html =~ ~s|href="mailto:help@acme.com"|
    refute has_element?(view, "#contact-loading")
  end

  test "empty values are hidden", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/contact")
    html = render_async(view)

    refute html =~ "tel:"
    refute html =~ "mailto:"
  end
end
