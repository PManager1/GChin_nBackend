defmodule UdoWeb.AdminSelfieLiveTest do
  # Not async: the selfie mode lives in the shared site settings row.
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Udo.PickingFixtures

  alias Udo.Orders.Selfie

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = admin!()
    worker = provider!("Maria")
    {:ok, conn: login(conn, admin), admin: admin, worker: worker}
  end

  test "the Selfies card on /a links to the page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a")
    assert has_element?(view, ~s|a[href="/a/selfie"]|)
  end

  test "saves the mode and lists workers", %{conn: conn, admin: admin} do
    {:ok, view, html} = live(conn, ~p"/a/selfie")
    assert html =~ "Maria"
    assert html =~ "No selfie yet"

    view |> element(~s|button[phx-value-mode="first_time"]|) |> render_click()
    assert Selfie.mode() == "first_time"
    assert Udo.SiteVariables.selfie_mode()["by"] == to_string(admin.id)
  end

  test "Ask for selfie takes a free online worker offline", %{conn: conn, worker: worker} do
    :ok = Udo.Orders.set_online(worker.id, true)
    {:ok, view, _html} = live(conn, ~p"/a/selfie")

    html = view |> element(~s|#w-#{worker.id} button[phx-click="ask"]|) |> render_click()
    assert html =~ "Selfie requested"
    refute Udo.Orders.online?(worker.id)
    assert Selfie.needed(worker.id) == "requested"
  end

  test "non-admins can't open it", %{worker: worker} do
    conn = login(build_conn(), worker)
    assert {:error, {:redirect, _}} = live(conn, ~p"/a/selfie")
  end
end
