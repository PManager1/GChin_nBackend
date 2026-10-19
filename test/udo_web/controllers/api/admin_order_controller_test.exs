defmodule UdoWeb.Api.AdminOrderControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  setup %{conn: conn} do
    {:ok, conn: conn, order: order!(user!())}
  end

  test "changing status needs a signed-in admin", %{conn: conn, order: order} do
    path = ~p"/api/v1/admin/orders/#{order.id}/status"

    assert conn |> patch(path, %{status: "in_transit"}) |> json_response(401)

    assert %{"error" => "Admins only"} =
             conn |> authed(user!()) |> patch(path, %{status: "in_transit"}) |> json_response(403)

    assert Udo.Repo.get!(Udo.Orders.Order, order.id).status == "confirmed"
  end

  describe "admin API lock (:admin_api pipeline)" do
    test "admin routes refuse no token (401) and non-admins (403)", %{conn: conn} do
      user = user!()

      for {method, path} <- [
            {:get, "/api/v1/admin/users"},
            {:post, "/api/v1/admin/brands/some-brand/products"},
            {:delete, "/api/v1/admin/brands/some-brand"},
            {:post, "/api/v1/brands/some-brand/locations"},
            {:delete, "/api/v1/admin/locations/some-location"}
          ] do
        assert conn |> dispatch(@endpoint, method, path, %{}) |> json_response(401)

        assert %{"error" => "Admins only"} =
                 conn |> authed(user) |> dispatch(@endpoint, method, path, %{}) |> json_response(403)
      end
    end

    test "an admin gets through", %{conn: conn} do
      assert conn |> authed(admin!()) |> get(~p"/api/v1/admin/users") |> json_response(200)
    end

    test "public brand reads still need no token", %{conn: conn} do
      refute conn |> get(~p"/api/v1/brands") |> Map.get(:status) in [401, 403]
      refute conn |> get(~p"/api/v1/brands/some-brand/locations") |> Map.get(:status) in [401, 403]
    end
  end

  test "an admin moves the order; bad moves get a readable error", %{conn: conn, order: order} do
    admin = admin!()
    path = ~p"/api/v1/admin/orders/#{order.id}/status"

    assert %{"data" => %{"status" => "in_transit"}} =
             conn |> authed(admin) |> patch(path, %{status: "in_transit", notify: false}) |> json_response(200)

    assert %{"error" => "Can't move an order from in_transit to pending"} =
             conn |> authed(admin) |> patch(path, %{status: "pending"}) |> json_response(422)

    assert %{"error" => "No shopper" <> _} =
             conn |> authed(admin) |> patch(~p"/api/v1/admin/orders/#{order!(user!()).id}/status", %{status: "picking"}) |> json_response(409)
  end

  test "the users and orders lists need a signed-in admin", %{conn: conn} do
    for path <- [~p"/api/v1/admin/users", ~p"/api/v1/admin/orders"] do
      assert conn |> get(path) |> json_response(401)
      assert conn |> authed(user!()) |> get(path) |> json_response(403)
      assert conn |> authed(admin!()) |> get(path) |> json_response(200)
    end

    victim = user!()
    assert conn |> delete(~p"/api/v1/admin/users/#{victim.id}") |> json_response(401)
    assert Udo.Repo.get(Udo.Accounts.User, victim.id)
  end
end
