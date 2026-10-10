defmodule UdoWeb.ProfileLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  # Logged out on purpose: a signed-in mount calls ProfileAPI.fetch_profile (Supabase over HTTP).
  test "Log out submits the hidden DELETE /session form", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/profile")

    refute has_element?(view, ~s|form[action="/session"][phx-trigger-action]|)

    view |> element("button[phx-click=logout]") |> render_click()

    assert has_element?(view, ~s|form[action="/session"][phx-trigger-action]|)
    assert has_element?(view, ~s|form[action="/session"] input[name="_method"][value="delete"]|)
  end
end
