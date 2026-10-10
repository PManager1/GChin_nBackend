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

  describe "App updates - Min Version card" do
    test "lowering or keeping a min saves right away", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin")

      view |> form("#min-version-form", mv: %{"ic_min_version" => "0.0.0"}) |> render_submit()

      refute has_element?(view, "#min-version-confirm")
      assert Udo.AppVersion.get()["ic_min_version"] == "0.0.0"
    end

    test "raising a min asks first, with the launches that would be blocked", %{conn: conn} do
      for _ <- 1..2, do: Udo.AppVersion.record_seen("ac", "1.0")
      {:ok, view, _html} = live(conn, ~p"/admin")

      html = view |> form("#min-version-form", mv: %{"ac_min_version" => "1.2"}) |> render_submit()

      assert html =~ "AC min 0.0.0 → 1.2."
      assert html =~ "2 launches in the last 30 days are below this"
      assert html =~ "No one has opened version 1.2 yet"
      assert Udo.AppVersion.get()["ac_min_version"] == "0.0.0"

      view |> element("button", "Yes, save") |> render_click()
      assert Udo.AppVersion.get()["ac_min_version"] == "1.2"
    end

    test "cancel on the confirm saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin")
      view |> form("#min-version-form", mv: %{"ip_min_version" => "3.0"}) |> render_submit()
      view |> element("button", "Cancel") |> render_click()

      refute has_element?(view, "#min-version-confirm")
      assert Udo.AppVersion.get()["ip_min_version"] == "0.0.0"
    end

    test "a bad version shows an error and saves nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin")
      html = view |> form("#min-version-form", mv: %{"ic_min_version" => "abc"}) |> render_submit()

      assert html =~ "use numbers like 1.2.0"
      assert Udo.AppVersion.get()["ic_min_version"] == "0.0.0"
    end

    test "the preview follows the typing, and saving the message never changes a min", %{conn: conn} do
      {:ok, _} = Udo.AppVersion.update(%{"ap_min_version" => "1.1"})
      {:ok, view, _html} = live(conn, ~p"/admin")

      view
      |> form("#update-message-form", msg: %{"pro_update_title" => "Update to keep getting jobs"})
      |> render_change()

      assert view |> element("#preview-pro") |> render() =~ "Update to keep getting jobs"

      view
      |> form("#update-message-form", msg: %{"pro_update_title" => "Update to keep getting jobs"})
      |> render_submit()

      assert Udo.AppVersion.get()["pro_update_title"] == "Update to keep getting jobs"
      assert Udo.AppVersion.get()["ap_min_version"] == "1.1"
    end

    test "versions in use, with a tag on versions below the min", %{conn: conn} do
      Udo.AppVersion.record_seen("ic", "1.0")
      Udo.AppVersion.record_seen("ic", "1.3")
      {:ok, _} = Udo.AppVersion.update(%{"ic_min_version" => "1.2"})
      {:ok, view, _html} = live(conn, ~p"/admin")

      seen = view |> element("#seen-ic") |> render()
      assert seen =~ "1.3"
      assert seen =~ "1.0"
      assert seen =~ "will be blocked"
      assert view |> element("#seen-ac") |> render() =~ "No launches reported yet."
    end
  end
end
