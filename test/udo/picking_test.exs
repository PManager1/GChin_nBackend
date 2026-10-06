defmodule Udo.PickingTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.{Money, Picking, Repo}
  alias Udo.Orders.{Order, Status}
  alias Udo.Picking.Items

  # 2 × 3.49 + 1 × 1.25 = 8.23; tax 8% = 0.66; + delivery 2.00 + service 1.00 = 11.89
  defp order!(user, extra \\ %{}) do
    items = [
      Items.new_line(%{"name" => "Milk", "price" => 3.49, "qty" => 2}),
      Items.new_line(%{"name" => "Bread", "price" => "1.25", "qty" => 1})
    ]

    %Order{}
    |> Order.changeset(
      Map.merge(
        %{
          user_id: user.id,
          brand_id: "brand-1",
          brand_name: "Store",
          subtotal: "8.23",
          delivery_fee: "2.00",
          service_fee: "1.00",
          tax: "0.66",
          tip: "0.00",
          total_amount: "11.89",
          delivery_address: %{"street" => "1 Main St"},
          items_snapshot: items,
          status: "confirmed"
        },
        extra
      )
    )
    |> Repo.insert!()
  end

  # Puts an order into a state Step 2 will reach through claim/update_item.
  defp force!(order, attrs) do
    order |> Order.pick_changeset(attrs) |> Repo.update!()
  end

  defp line(order, name), do: Enum.find(order.items_snapshot, &(&1["name"] == name))

  defp set_item(order, name, fields) do
    Enum.map(order.items_snapshot, fn item ->
      if item["name"] == name, do: Map.merge(item, fields), else: item
    end)
  end

  describe "Money" do
    test "floats convert through their two-decimal text, never a binary tail" do
      assert Money.to_string(3.49) == "3.49"
      assert Money.to_string(0.1 + 0.2) == "0.30"
      assert Money.to_string("1.255") == "1.26"
      assert Money.mult("3.49", 2) == Decimal.new("6.98")
      assert Money.mult("2.99", "1.6") == Decimal.new("4.78")
    end
  end

  describe "Status" do
    test "ranks only go up, except picking → confirmed on release" do
      assert Status.advance?("confirmed", "picking")
      assert Status.advance?("picking", "confirmed")
      refute Status.advance?("picked", "picking")
      refute Status.advance?("picked", "confirmed")
      assert Status.advance?("picking", "cancelled")
      refute Status.advance?("cancelled", "pending")
      refute Status.advance?("completed", "cancelled")
      assert Status.rank("cancelled") == nil
      refute Status.claimable?("cancelled")
      assert Status.label("something_new") == "In progress"
    end
  end

  describe "write guards" do
    test "the general changeset can't change status, items or money on a placed order" do
      order = order!(user!())

      for attrs <- [%{status: "completed"}, %{items_snapshot: []}, %{total_amount: "0.00"}] do
        changeset = Order.changeset(order, attrs)
        refute changeset.valid?
        assert [{_field, {_, [reason: :use_picking_module]}}] = changeset.errors
      end
    end

    test "pick_changeset refuses to move status backwards" do
      order = order!(user!(), %{status: "pending"}) |> force!(%{status: "picked"})

      refute Order.pick_changeset(order, %{status: "picking"}).valid?
      refute Order.pick_changeset(order, %{status: "confirmed"}).valid?
      assert Order.pick_changeset(order, %{status: "in_transit"}).valid?
    end

    test "admin delete is refused for an order a shopper has claimed and not finished" do
      user = user!()
      unclaimed = order!(user)
      claimed = order!(user) |> force!(%{claimed_at: DateTime.utc_now(), status: "picking"})

      assert Udo.Admin.AdminOrders.delete_order(unclaimed.id) == :ok
      assert Udo.Admin.AdminOrders.delete_order(claimed.id) == {:error, :use_admin_cancel}

      {:ok, _} = Picking.admin_cancel(claimed.id, "store closed")
      assert Udo.Admin.AdminOrders.delete_order(claimed.id) == :ok
    end
  end

  describe "customer_edit/4" do
    test "edits by line_id, recomputes exact totals, bumps versions and rev, broadcasts after commit" do
      user = user!()
      order = order!(user)
      milk = line(order, "Milk")
      Picking.subscribe(order.id)

      assert {:ok, order} = Picking.customer_edit(order.id, user, milk["line_id"], :inc)

      # 3 × 3.49 + 1.25 = 11.72; tax 0.94; total 15.66
      assert order.subtotal == Decimal.new("11.72")
      assert order.tax == Decimal.new("0.94")
      assert order.total_amount == Decimal.new("15.66")
      assert order.estimated_total == Decimal.new("15.66")
      assert order.item_count == 4
      assert order.rev == 1

      milk = line(order, "Milk")
      assert milk["qty"] == 3
      assert milk["line_total"] == "10.47"
      assert milk["version"] == 1
      assert line(order, "Bread")["version"] == 0

      assert_receive {:picking_event, %{kind: :items_edited, order: %Order{rev: 1}}}

      assert {:ok, order} = Picking.customer_edit(order.id, user, milk["line_id"], :remove)
      assert [%{"name" => "Bread"}] = order.items_snapshot
      assert order.total_amount == Decimal.new("4.35")
    end

    test "only the owner, and never once a shopper holds the order" do
      user = user!()
      order = order!(user)
      milk = line(order, "Milk")

      assert Picking.customer_edit(order.id, user!(), milk["line_id"], :inc) == {:error, :forbidden}

      shopper = user!()
      force!(order, %{shopper_id: shopper.id, claimed_at: DateTime.utc_now(), status: "picking"})
      assert Picking.customer_edit(order.id, user, milk["line_id"], :inc) == {:error, :not_editable}
    end

    test "a line that is no longer pending can't be edited, even with no shopper" do
      user = user!()
      order = order!(user)
      order = force!(order, %{items_snapshot: set_item(order, "Milk", %{"pick_status" => "removed"})})

      assert Picking.customer_edit(order.id, user, line(order, "Milk")["line_id"], :inc) ==
               {:error, :not_editable}
    end

    test "after the first claim, edits move only estimated_total" do
      user = user!()

      order =
        order!(user)
        |> force!(%{claimed_at: DateTime.utc_now(), released_at: DateTime.utc_now()})

      {:ok, order} = Picking.customer_edit(order.id, user, line(order, "Bread")["line_id"], :inc)

      assert order.total_amount == Decimal.new("11.89")
      assert order.subtotal == Decimal.new("8.23")
      # 2 × 3.49 + 2 × 1.25 = 9.48; tax 0.76; total 13.24
      assert order.estimated_total == Decimal.new("13.24")
    end

    test "old orders: float prices and missing line_ids are normalized on first write" do
      user = user!()
      order = order!(user)

      Repo.query!(
        "UPDATE orders SET items_snapshot = $1 WHERE id = $2",
        [[%{"name" => "Eggs", "price" => 3.49, "qty" => 1}], Ecto.UUID.dump!(order.id)]
      )

      {:ok, order} = Picking.admin_cancel(order.id)
      [eggs] = order.items_snapshot
      assert is_binary(eggs["line_id"])
      assert eggs["unit_price"] == "3.49"
      assert eggs["price"] == 3.49
      assert eggs["qty"] == 1
    end
  end

  describe "customer rules" do
    test "cancel is free with no shopper and with a shopper who has picked nothing" do
      user = user!()
      order = order!(user)
      assert Picking.can_cancel?(order)

      order = force!(order, %{shopper_id: user!().id, claimed_at: DateTime.utc_now(), status: "picking"})
      assert Picking.can_cancel?(order)
      assert Picking.cancel_route(order) == nil

      assert {:ok, %Order{status: "cancelled", cancelled_by: "customer", rev: rev}} =
               Picking.customer_cancel(order.id, user)

      # Repeating it is a no-op, not an error.
      assert {:ok, %Order{rev: ^rev}} = Picking.customer_cancel(order.id, user)
    end

    test "cancel is blocked once the shopper picked an item, and routes to the shopper" do
      user = user!()
      order = order!(user)

      order =
        force!(order, %{
          shopper_id: user!().id,
          claimed_at: DateTime.utc_now(),
          status: "picking",
          items_snapshot: set_item(order, "Milk", %{"pick_status" => "found"})
        })

      refute Picking.can_cancel?(order)
      assert Picking.cancel_route(order) == "message_shopper"
      assert Picking.customer_cancel(order.id, user) == {:error, {:cannot_cancel, "message_shopper"}}
    end

    test "a released order shows 'finding' and can be cancelled" do
      user = user!()

      order =
        order!(user)
        |> force!(%{claimed_at: DateTime.utc_now(), released_at: DateTime.utc_now(), release_reason: "idle"})

      assert Picking.shopper_state(order) == "finding"
      assert Picking.can_cancel?(order)
      assert {:ok, %Order{status: "cancelled"}} = Picking.customer_cancel(order.id, user)
    end

    test "nobody but the owner can cancel as the customer" do
      order = order!(user!())
      assert Picking.customer_cancel(order.id, user!()) == {:error, :forbidden}
      assert Picking.customer_cancel(Ecto.UUID.generate(), user!()) == {:error, :not_found}
      assert Picking.customer_cancel("not-a-uuid", user!()) == {:error, :not_found}
    end
  end

  describe "snapshot lines" do
    test "new lines keep the legacy shape and add exact fields plus catalog facts" do
      Repo.query!(
        "INSERT INTO products (id, name, unit_of_measure, sold_by_weight) VALUES ('prod_bananas', 'Bananas', 'lb', true)"
      )

      info = Udo.Products.line_info(["prod_bananas", "unknown", nil])
      line = Items.new_line(%{product_id: "prod_bananas", name: "Bananas", price: 0.59, quantity: 3}, info["prod_bananas"])

      assert %{
               "price" => 0.59,
               "qty" => 3,
               "unit_price" => "0.59",
               "line_total" => "1.77",
               "sold_by_weight" => true,
               "unit" => "lb",
               "pick_status" => "pending",
               "version" => 0
             } = line

      refute Map.has_key?(line, "quantity")
      assert map_size(info) == 1
    end

    test "OrderJSON keeps price a number and adds the customer rule fields" do
      order = order!(user!())
      data = UdoWeb.Api.OrderJSON.show(%{order: order}).data

      assert [%{"price" => 3.49} | _] = data.items_snapshot
      assert data.can_cancel == true
      assert data.cancel_route == nil
      assert data.shopper_state == "none"
      assert data.rev == 0
    end
  end
end
