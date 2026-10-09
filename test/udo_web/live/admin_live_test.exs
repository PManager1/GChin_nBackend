defmodule UdoWeb.AdminLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Repo

  setup %{conn: conn} do
    user = user!()
    Repo.insert!(%AdminProfile{id: user.id, roles: ["admin"]})
    token = Udo.Accounts.generate_user_session_token(user)

    {:ok, conn: init_test_session(conn, %{"user_token" => token})}
  end

  test "shows the cards copied from the SUS-this admin, linking to SUS-this", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin")

    assert html =~ "Users Management"
    assert html =~ "Zone Interests"
    assert html =~ "App updates - Min Version"
    assert has_element?(view, ~s|a[href="http://localhost:5000/admin/users"]|, "Open Users Page")
    assert has_element?(view, ~s|a[href="http://localhost:5000/admin/brandinfo"]|, "open BrandInfo")
  end
end
