defmodule UdoWeb.OrderLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Orders.Order
  alias Udo.Picking.Items
  alias Udo.Repo

  setup %{conn: conn} do
    user = user!()
    token = Udo.Accounts.generate_user_session_token(user)

    order =
      %Order{}
      |> Order.changeset(%{
        user_id: user.id,
        brand_id: "brand-1",
        brand_name: "Store",
        subtotal: "6.98",
        delivery_fee: "2.00",
        service_fee: "1.00",
        tax: "0.56",
        tip: "0.00",
        total_amount: "10.54",
        delivery_address: %{"street" => "1 Main St"},
        items_snapshot: [Items.new_line(%{"name" => "Milk", "price" => 3.49, "qty" => 2})],
        status: "confirmed"
      })
      |> Repo.insert!()

    {:ok, conn: init_test_session(conn, %{"user_token" => token}), order: order}
  end

  defp click(view, event, order, extra \\ %{}) do
    [%{"line_id" => line_id}] = order.items_snapshot
    render_click(view, event, Map.merge(%{"order-id" => order.id, "line-id" => line_id}, extra))
  end

  test "card header is the store link with order number and date beneath", %{conn: conn, order: order} do
    {:ok, view, html} = live(conn, ~p"/orders")

    assert has_element?(view, ~s|a[href="/gstore/brand-1"]|, "Store")
    %Order{order_number: number} = Repo.get!(Order, order.id)
    assert is_binary(number)
    assert has_element?(view, ~s|a[href="/gstore/brand-1"]|, number)
    assert html =~ "Chat"
  end

  test "quantity changes go by line_id and recompute the order total", %{conn: conn, order: order} do
    {:ok, view, _html} = live(conn, ~p"/orders")

    click(view, "update_item_qty", order, %{"action" => "inc"})

    order = Repo.get!(Order, order.id)
    assert [%{"qty" => 3}] = order.items_snapshot
    # 3 × 3.49 = 10.47; tax 0.84; + 3.00 fees = 14.31
    assert order.total_amount == Decimal.new("14.31")
  end

  test "once a shopper holds the order, edits are refused", %{conn: conn, order: order} do
    order
    |> Order.pick_changeset(%{shopper_id: user!().id, claimed_at: DateTime.utc_now(), status: "picking"})
    |> Repo.update!()

    {:ok, view, html} = live(conn, ~p"/orders")
    assert html =~ "Shopping"
    refute has_element?(view, "a", "Edit items in store")

    assert click(view, "delete_item", order) =~ "can&#39;t be changed"
    assert [%{"qty" => 2}] = Repo.get!(Order, order.id).items_snapshot
  end
end
