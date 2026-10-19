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

  describe "shown_email/2" do
    alias UdoWeb.ProfileLive

    test "the sign-in email shows when the profile has none" do
      user = %Udo.Accounts.User{email: "jay@example.com"}
      assert ProfileLive.shown_email(%{email: ""}, user) == "jay@example.com"
      assert ProfileLive.shown_email(%{"name" => ""}, user) == "jay@example.com"
    end

    test "an email saved on the profile wins" do
      user = %Udo.Accounts.User{email: "jay@example.com"}
      assert ProfileLive.shown_email(%{email: "work@example.com"}, user) == "work@example.com"
    end

    test "no email anywhere: blank, never a crash" do
      assert ProfileLive.shown_email(%{email: ""}, %Udo.Accounts.User{email: nil}) == ""
      assert ProfileLive.shown_email(%{}, nil) == ""
    end
  end

end
