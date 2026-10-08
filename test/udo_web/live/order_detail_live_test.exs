defmodule UdoWeb.OrderDetailLiveTest do
  use UdoWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{Repo, Tracking}
  alias Udo.Orders.Order

  setup %{conn: conn} do
    previous = Application.get_env(:udo, :mapbox_public_token)
    Application.put_env(:udo, :mapbox_public_token, "pk.test")
    on_exit(fn -> Application.put_env(:udo, :mapbox_public_token, previous) end)

    customer = user!()
    worker = provider!("Maria")
    order = order!(customer) |> Order.pick_changeset(%{status: "in_transit", shopper_id: worker.id}) |> Repo.update!()
    conn = init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(customer)})
    {:ok, conn: conn, order: order, worker: worker}
  end

  defp log_point!(order, worker, at) do
    {:ok, p} = Tracking.validate_point(%{"lat" => 38.9, "lng" => -77.03, "accuracy" => 5}, at)
    {:logged, _} = Tracking.maybe_log(order.id, worker.id, p, nil)
  end

  test "the map and its data load only after the toggle", %{conn: conn, order: order, worker: worker} do
    log_point!(order, worker, ~U[2026-10-08 12:00:00.000000Z])
    {:ok, view, html} = live(conn, ~p"/orders/#{order.id}")

    assert html =~ "View tracking map"
    refute html =~ "data-path"
    refute html =~ "mapbox"

    html = view |> element("#toggle-tracking-map") |> render_click()
    assert html =~ ~s(phx-hook="UdoWeb.OrderDetailLive.TrackingMap")
    assert html =~ "38.9"
  end

  test "reopening the map doesn't double live points", %{conn: conn, order: order} do
    {:ok, view, _html} = live(conn, ~p"/orders/#{order.id}")

    for _ <- 1..3, do: view |> element("#toggle-tracking-map") |> render_click()

    {:ok, p} = Tracking.validate_point(%{"lat" => 38.91, "lng" => -77.02, "accuracy" => 5})
    Tracking.broadcast(order.id, p)

    assert_push_event(view, "tracking:point", %{lat: 38.91})
    refute_push_event(view, "tracking:point", _, 100)
  end

  test "shows when delivery ends", %{conn: conn, order: order} do
    {:ok, view, _html} = live(conn, ~p"/orders/#{order.id}")
    view |> element("#toggle-tracking-map") |> render_click()

    Tracking.broadcast_ended(order.id, "completed")
    assert render(view) =~ "Delivered"
  end

  test "someone else's order redirects to the list", %{conn: conn} do
    other = order!(user!())
    assert {:error, {:live_redirect, %{to: "/orders"}}} = live(conn, ~p"/orders/#{other.id}")
  end
end
