defmodule Udo.PickingWorkerTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.Picking
  alias Udo.Orders.Order

  setup do
    customer = user!()
    worker = provider!()
    {:ok, order} = Picking.claim(order!(customer).id, worker)
    {:ok, customer: customer, worker: worker, order: order}
  end

  defp pick(order, worker, name, params) do
    item = line(order, name)
    Picking.update_item(order.id, worker, item["line_id"], Map.put_new(params, "base_version", item["version"]))
  end

  describe "claim/2" do
    test "takes the order once, captures checkout totals, repeats are no-ops", ctx do
      %{order: order, worker: worker} = ctx

      assert order.status == "picking"
      assert order.shopper_id == worker.id
      assert order.checkout_totals["total_amount"] == "13.16"
      rev = order.rev

      assert {:ok, %Order{rev: ^rev}} = Picking.claim(order.id, worker)
      assert Picking.claim(order.id, provider!("Other")) == {:error, :claimed_by_other}
    end

    test "a cancelled order can't be claimed", %{customer: customer} do
      {:ok, cancelled} = Picking.customer_cancel(order!(customer).id, customer)
      assert Picking.claim(cancelled.id, provider!()) == {:error, :not_claimable}
    end
  end

  describe "update_item/4" do
    test "the server decides found vs short from quantity_picked", %{order: order, worker: worker} do
      {:ok, order} = pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 1})
      milk = line(order, "Milk")
      assert milk["pick_status"] == "short"
      assert milk["quantity_picked"] == 1
      assert milk["line_total"] == "3.49"

      {:ok, order} = pick(order, worker, "Bread", %{"status" => "found"})
      assert line(order, "Bread")["pick_status"] == "found"

      # 3.49 + 1.25 + 1.18 (bananas still as requested) = 5.92; tax 0.47; + 3.00 = 9.39
      assert order.estimated_total == Decimal.new("9.39")
      # Checkout money is frozen after the claim.
      assert order.total_amount == Decimal.new("13.16")
    end

    test "by-weight lines take a weight; over the soft cap is flagged, over the hard cap refused", ctx do
      %{order: order, worker: worker} = ctx

      assert pick(order, worker, "Bananas", %{"status" => "found"}) == {:error, :weight_required}
      assert pick(order, worker, "Bananas", %{"status" => "found", "weight" => "9"}) == {:error, :weight_out_of_range}

      {:ok, order} = pick(order, worker, "Bananas", %{"status" => "found", "weight" => "2.6"})
      assert %{"weight" => "2.6", "weight_flag" => false, "line_total" => "1.53"} = line(order, "Bananas")

      {:ok, order} = pick(order, worker, "Bananas", %{"status" => "found", "weight" => "3.5"})
      assert line(order, "Bananas")["weight_flag"] == true
    end

    test "quantity outside 1..qty is refused", %{order: order, worker: worker} do
      assert pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 3}) == {:error, :invalid_quantity}
      assert pick(order, worker, "Milk", %{"status" => "found", "quantity_picked" => 0}) == {:error, :invalid_quantity}
    end

    test "out of stock keeps the reason and note, and costs nothing", %{order: order, worker: worker} do
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "out_of_stock", "note" => "  Shelf empty  "})

      assert %{"pick_status" => "out_of_stock", "reason" => "Out of stock", "worker_note" => "Shelf empty",
               "line_total" => "0.00"} = line(order, "Bread")
    end

    test "a retry with the same client_op_id is answered with the current state, even with a stale base", ctx do
      %{order: order, worker: worker} = ctx
      milk = line(order, "Milk")
      params = %{"status" => "found", "base_version" => milk["version"], "client_op_id" => "op-1"}

      {:ok, after_first} = Picking.update_item(order.id, worker, milk["line_id"], params)
      {:ok, after_retry} = Picking.update_item(order.id, worker, milk["line_id"], params)

      assert after_retry.rev == after_first.rev
      assert line(after_retry, "Milk")["version"] == milk["version"] + 1
    end

    test "an older op (new id, stale base_version) can't overwrite a newer one", ctx do
      %{order: order, worker: worker} = ctx
      milk = line(order, "Milk")

      {:ok, _} = Picking.update_item(order.id, worker, milk["line_id"],
        %{"status" => "found", "base_version" => milk["version"], "client_op_id" => "op-new"})

      assert {:error, {:stale, current}} =
               Picking.update_item(order.id, worker, milk["line_id"],
                 %{"status" => "out_of_stock", "base_version" => milk["version"], "client_op_id" => "op-old"})

      assert current["pick_status"] == "found"
    end

    test "only one line is 'being picked' at a time, and undo returns a line to pending", ctx do
      %{order: order, worker: worker} = ctx

      {:ok, order} = pick(order, worker, "Milk", %{"status" => "picking"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "picking"})
      assert line(order, "Milk")["pick_status"] == "pending"
      assert line(order, "Bread")["pick_status"] == "picking"

      {:ok, order} = pick(order, worker, "Bread", %{"status" => "found"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "pending"})
      assert line(order, "Bread")["pick_status"] == "pending"
      refute Map.has_key?(line(order, "Bread"), "quantity_picked")
    end

    test "only the shopper holding the order can pick", %{order: order} do
      assert pick(order, provider!("Other"), "Milk", %{"status" => "found"}) == {:error, :not_your_order}
    end
  end

  describe "unclaim/2" do
    test "resets the shopper's picks, keeps the order's checkout totals, and lets the customer cancel", ctx do
      %{order: order, worker: worker, customer: customer} = ctx
      {:ok, order} = pick(order, worker, "Milk", %{"status" => "found"})
      {:ok, order} = pick(order, worker, "Bread", %{"status" => "out_of_stock"})
      refute Picking.can_cancel?(order)

      {:ok, order} = Picking.unclaim(order.id, worker)

      assert order.status == "confirmed"
      assert order.shopper_id == nil
      assert order.release_reason == "worker_unclaimed"
      assert Enum.all?(order.items_snapshot, &(&1["pick_status"] == "pending"))
      assert order.checkout_totals["total_amount"] == "13.16"
      assert Picking.shopper_state(order) == "finding"
      assert Picking.can_cancel?(order)

      # Repeating it is a no-op.
      assert {:ok, %Order{rev: rev}} = Picking.unclaim(order.id, worker)
      assert rev == order.rev

      # The next shopper starts clean, and the first-claim totals stay.
      next = provider!("Next")
      {:ok, reclaimed} = Picking.claim(order.id, next)
      assert reclaimed.checkout_totals == order.checkout_totals

      # A shopper with nothing picked yet doesn't block the customer's cancel.
      assert {:ok, %Order{status: "cancelled"}} = Picking.customer_cancel(order.id, customer)
    end
  end

  test "changes broadcast on picking:<id> after commit", %{order: order, worker: worker} do
    Picking.subscribe(order.id)
    {:ok, updated} = pick(order, worker, "Milk", %{"status" => "found"})
    rev = updated.rev
    assert_receive {:picking_event, %{kind: :item_updated, order: %Order{rev: ^rev}}}
  end
end
