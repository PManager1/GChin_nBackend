defmodule Udo.PickingCompleteTest do
  use Udo.DataCase, async: true

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{Messages, Payments, Picking, Repo}
  alias Udo.Orders.Order
  alias Udo.Picking.{Notify, Sweeper}

  setup :verify_on_exit!

  setup do
    customer = user!()
    worker = provider!()

    # Card held for the fixture total (13.16) plus the buffer.
    order =
      order!(customer)
      |> Order.pick_changeset(%{payment_status: "authorized"})
      |> Ecto.Changeset.change(payment_intent_id: "pi_1", authorized_cents: Payments.hold_cents("13.16"))
      |> Repo.update!()

    {:ok, order} = Picking.claim(order.id, worker)
    {:ok, customer: customer, worker: worker, order: order}
  end

  defp pick(order, worker, name, status, extra \\ %{}) do
    line = line(order, name)
    params = Map.merge(%{"status" => status, "base_version" => line["version"]}, extra)
    {:ok, order} = Picking.update_item(order.id, worker, line["line_id"], params)
    order
  end

  # Everything found; bananas weigh exactly 2 lb, so the total stays 13.16.
  defp pick_all(order, worker) do
    order
    |> pick(worker, "Milk", "found")
    |> pick(worker, "Bread", "found")
    |> pick(worker, "Bananas", "found", %{"weight" => "2"})
  end

  test "can't finish with items left", ctx do
    order = pick(ctx.order, ctx.worker, "Milk", "found")

    assert {:error, {:unfinished, open}} = Picking.complete(order.id, ctx.worker)
    assert Enum.sort(open) == Enum.sort([line(order, "Bread")["line_id"], line(order, "Bananas")["line_id"]])
    assert Repo.get!(Order, order.id).status == "picking"
  end

  test "finishing writes the final totals and charges exactly that from the hold", ctx do
    order = ctx.order |> pick(ctx.worker, "Milk", "short", %{"quantity_picked" => 1}) |> pick(ctx.worker, "Bread", "found")
    order = pick(order, ctx.worker, "Bananas", "found", %{"weight" => "2"})

    # Milk 1 × 3.49 + Bread 1.25 + Bananas 1.18 = 5.92; tax 0.47; fees 3.00 → 9.39
    expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 939, key ->
      assert key == "capture:#{order.id}"
      {:ok, %{id: "pi_1", status: "succeeded"}}
    end)

    {:ok, done} = Picking.complete(order.id, ctx.worker)
    assert done.status == "picked"
    assert Decimal.equal?(done.total_amount, Decimal.new("9.39"))
    assert Decimal.equal?(done.subtotal, Decimal.new("5.92"))
    assert done.picking_completed_at

    saved = Repo.get!(Order, order.id)
    assert saved.payment_status == "captured"
    assert [%{"type" => "picked", "final_total" => "9.39", "checkout_total" => "13.16"}] = saved.final_adjustments

    # Repeating is a no-op (no second capture).
    assert {:ok, %Order{status: "picked"}} = Picking.complete(order.id, ctx.worker)
  end

  test "an approved replacement still to re-pick after a hand-over blocks finishing", ctx do
    order = pick_all(ctx.order, ctx.worker)
    bread = line(order, "Bread")
    bread_id = bread["line_id"]

    items =
      Enum.map(order.items_snapshot, fn
        %{"line_id" => ^bread_id} = item ->
          Map.merge(item, %{"pick_status" => "replaced", "substitute_picked" => false,
                            "substitute" => %{"name" => "Rye", "unit_price" => "1.25"}})

        item ->
          item
      end)

    Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [items_snapshot: items])

    assert {:error, {:unfinished, [id]}} = Picking.complete(order.id, ctx.worker)
    assert id == bread["line_id"]
  end

  test "nothing available: the order is cancelled and the hold released", ctx do
    order =
      ctx.order
      |> pick(ctx.worker, "Milk", "out_of_stock")
      |> pick(ctx.worker, "Bread", "out_of_stock")
      |> pick(ctx.worker, "Bananas", "out_of_stock")

    expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{id: "pi_1", status: "canceled"}} end)

    {:ok, cancelled} = Picking.complete(order.id, ctx.worker)
    assert cancelled.status == "cancelled"
    assert cancelled.cancelled_by == "shopper"
    assert Repo.get!(Order, order.id).payment_status == "canceled"
    assert {"Order cancelled", _} = Notify.message(cancelled, :completed, "Maria")
  end

  test "a capture that finds the hold gone marks the payment failed", ctx do
    order = pick_all(ctx.order, ctx.worker)

    expect(Udo.PaymentsMock, :capture_intent, fn _, _, _ -> {:error, {:unexpected_state, "canceled"}} end)
    expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, %{id: "pi_1", status: "canceled"}} end)

    {:ok, _} = Picking.complete(order.id, ctx.worker)
    saved = Repo.get!(Order, order.id)
    assert saved.status == "picked"
    assert saved.payment_status == "failed"
  end

  test "a missed capture is retried by the sweeper a minute later", ctx do
    order = pick_all(ctx.order, ctx.worker)

    # Stripe down at complete: still only held.
    expect(Udo.PaymentsMock, :capture_intent, fn _, _, _ -> {:error, {:network, :timeout}} end)
    expect(Udo.PaymentsMock, :retrieve_intent, fn _ -> {:ok, %{id: "pi_1", status: "requires_capture"}} end)
    {:ok, _} = Picking.complete(order.id, ctx.worker)
    assert Repo.get!(Order, order.id).payment_status == "authorized"

    stub(Udo.PaymentsMock, :search_intents, fn _ -> {:ok, []} end)
    assert %{captures: 0} = Sweeper.sweep(DateTime.utc_now(), orphans: false)

    expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, key ->
      assert key == "capture:#{order.id}"
      {:ok, %{id: "pi_1", status: "succeeded"}}
    end)

    assert %{captures: 1} = Sweeper.sweep(DateTime.add(DateTime.utc_now(), 61), orphans: false)
    assert Repo.get!(Order, order.id).payment_status == "captured"
  end

  test "delivery: on the way, then delivered; the chat goes read-only", ctx do
    order = pick_all(ctx.order, ctx.worker)
    {:ok, order} = Picking.complete(order.id, ctx.worker)

    assert {:error, :not_your_order} = Picking.start_delivery(order.id, user!())
    {:ok, order} = Picking.start_delivery(order.id, ctx.worker)
    assert order.status == "in_transit"

    {:ok, order} = Picking.deliver(order.id, ctx.worker)
    assert order.status == "completed"
    assert order.delivered_at
    assert Messages.chat_state(order) == "read_only"
    assert {:ok, %Order{status: "completed"}} = Picking.deliver(order.id, ctx.worker)
  end

  describe "proof of delivery" do
    setup ctx do
      order = pick_all(ctx.order, ctx.worker)
      {:ok, order} = Picking.complete(order.id, ctx.worker)
      {:ok, order} = Picking.start_delivery(order.id, ctx.worker)
      {:ok, order: order}
    end

    test "with proof: true a photo (or a reason) is required", ctx do
      assert {:error, :photo_required} = Picking.deliver(ctx.order.id, ctx.worker, proof: true)
      assert {:error, :photo_required} = Picking.deliver(ctx.order.id, ctx.worker, proof: "true", photo_url: " ")
      assert Repo.get!(Order, ctx.order.id).status == "in_transit"
    end

    test "saves the R2 photo and the note; old builds without proof still deliver", ctx do
      {:ok, order} =
        Picking.deliver(ctx.order.id, ctx.worker,
          proof: true,
          photo_url: "https://r2.test/Deliveries/delivery_1.jpeg",
          note: "  Left by the side door  "
        )

      assert order.status == "completed"
      assert order.delivery_photo_url == "https://r2.test/Deliveries/delivery_1.jpeg"
      assert order.delivery_proof_note == "Left by the side door"
      assert order.delivery_no_photo_reason == nil
    end

    test "only our own Cloudflare photos are accepted", ctx do
      assert {:error, :invalid_photo} =
               Picking.deliver(ctx.order.id, ctx.worker, proof: true, photo_url: "https://evil.test/x.jpg")
    end

    test "a no-photo reason delivers and is kept for admin review", ctx do
      assert {:error, :invalid_no_photo_reason} =
               Picking.deliver(ctx.order.id, ctx.worker, proof: true, no_photo_reason: "lazy")

      assert {:error, :no_photo_details_required} =
               Picking.deliver(ctx.order.id, ctx.worker, proof: true, no_photo_reason: "other")

      {:ok, order} =
        Picking.deliver(ctx.order.id, ctx.worker,
          proof: true,
          no_photo_reason: "other",
          no_photo_details: "Customer asked for no photo"
        )

      assert order.status == "completed"
      assert order.delivery_photo_url == nil
      assert order.delivery_no_photo_reason == "other: Customer asked for no photo"
    end

    test "old builds send no proof and deliver as before", ctx do
      assert {:ok, %Order{status: "completed", delivery_photo_url: nil}} = Picking.deliver(ctx.order.id, ctx.worker)
    end
  end

  test "delivery steps need a picked order", ctx do
    assert {:error, :not_picked} = Picking.start_delivery(ctx.order.id, ctx.worker)
    assert {:error, :not_picked} = Picking.deliver(ctx.order.id, ctx.worker)
  end

  describe "customer pushes" do
    test "each step has its message; the customer's own cancel has none", ctx do
      assert {"Maria is shopping your order", _} = Notify.message(ctx.order, :claimed, "Maria")
      assert {"Finding you a new shopper", _} = Notify.message(ctx.order, :released, "Maria")
      assert {"Your order is picked", _} = Notify.message(%{ctx.order | status: "picked"}, :completed, "Maria")
      assert {"On the way", _} = Notify.message(ctx.order, :in_transit, "Maria")
      assert {"Delivered", _} = Notify.message(ctx.order, :delivered, "Maria")
      assert Notify.message(%{ctx.order | status: "cancelled", cancelled_by: "customer"}, :cancelled, "Maria") == nil
      assert {"Order cancelled", _} = Notify.message(%{ctx.order | status: "cancelled", cancelled_by: "admin"}, :cancelled, "Maria")
      assert Notify.message(ctx.order, :item_updated, "Maria") == nil
    end
  end
end
