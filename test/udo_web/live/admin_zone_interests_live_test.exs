defmodule UdoWeb.AdminZoneInterestsLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin)}
  end

  test "admin sees signups from the database, with the map", %{conn: conn} do
    {:ok, :joined} =
      Udo.ZoneInterests.join(user!().id, %{
        contact: "waiting@example.com",
        zip_code: "22201",
        latitude: 38.8816,
        longitude: -77.091
      })

    {:ok, view, html} = live(conn, ~p"/admin/zone-interests")

    assert html =~ "1 signup"
    assert html =~ "waiting@example.com"
    assert html =~ "22201"
    assert html =~ "38.881600"
    # The browser key (Maps JavaScript only), never the server key.
    assert has_element?(view, ~s|#zone-map[data-key="browser-test-key"]|)
  end

  test "shows the empty state when nobody signed up", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/zone-interests")

    assert html =~ "No zone interests recorded yet."
    refute has_element?(view, "#zone-map")
  end

  test "non-admins are sent home" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/zone-interests")
  end
end
