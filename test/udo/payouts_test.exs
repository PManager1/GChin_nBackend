defmodule Udo.PayoutsTest do
  use Udo.DataCase, async: true

  import ExUnit.CaptureLog
  import Mox
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{MoneyEvent, Picking, Repo, SiteVariables}
  alias Udo.Orders.Order
  alias Udo.Payments.Payouts

  setup :verify_on_exit!

  setup do
    {:ok, customer: user!(), worker: provider!(), admin: admin!()}
  end

  # A finished order whose card was charged, with its pay frozen and the payout set up.
  defp finished!(ctx, set \\ []) do
    order = order!(ctx.customer)
    finished = DateTime.add(DateTime.utc_now(), -5 * 3600) |> DateTime.truncate(:second)

    defaults = [
      status: "completed",
      shopper_id: ctx.worker.id,
      payment_intent_id: "pi_" <> Ecto.UUID.generate(),
      payment_status: "captured",
      delivered_at: finished,
      worker_pay_cents: 1000,
      payout_status: "pending",
      payout_details: %{"finished_at" => DateTime.to_iso8601(finished)}
    ]

    Repo.update_all(from(o in Order, where: o.id == ^order.id), set: Keyword.merge(defaults, set))
    Repo.get!(Order, order.id)
  end

  defp connect!(worker, account \\ "acct_1") do
    Repo.update_all(from(p in "profiles", where: p.id == type(^worker.id, :binary_id)), set: [stripe_connected_acct_id: account])
  end

  # The worker's account is ready, nothing was sent yet, and the charge was `received` cents.
  defp stripe_ready(received \\ 5_000) do
    stub(Udo.PaymentsMock, :retrieve_account, fn id -> {:ok, %{id: id, payouts_enabled: true}} end)
    stub(Udo.PaymentsMock, :list_transfers, fn _group -> {:ok, []} end)

    stub(Udo.PaymentsMock, :retrieve_intent, fn id ->
      {:ok, %{id: id, status: "succeeded", amount: received, amount_received: received, metadata: %{}, client_secret: nil,
              created: 0, latest_charge: "ch_1"}}
    end)
  end

  defp events(order, type), do: Repo.all(from(e in MoneyEvent, where: e.order_id == ^order.id and e.type == ^type))

  defp token, do: Ecto.UUID.generate()

  describe "paying" do
    test "pays once, from the order's charge, and writes a system history row", ctx do
      order = finished!(ctx)
      connect!(ctx.worker)
      stripe_ready()

      expect(Udo.PaymentsMock, :create_transfer, fn transfer, key ->
        assert transfer.amount_cents == 1000
        assert transfer.destination == "acct_1"
        assert transfer.source_transaction == "ch_1"
        assert transfer.transfer_group == "order_#{order.id}"
        assert key == "payout:#{order.id}"
        {:ok, %{id: "tr_1", amount: 1000}}
      end)

      assert Payouts.pay(order.id) == "paid"
      order = Repo.get!(Order, order.id)
      assert order.payout_status == "paid"
      assert order.transfer_id == "tr_1"
      assert [%MoneyEvent{actor: "system", cents: 1000, stripe_id: "tr_1"}] = events(order, "paid")

      # Paid is final: nothing more is sent.
      assert Payouts.pay(order.id) == :skipped
    end

    test "a lost answer then a retry days later finds the transfer in Stripe: still one transfer", ctx do
      order = finished!(ctx)
      connect!(ctx.worker)
      stripe_ready()

      expect(Udo.PaymentsMock, :create_transfer, 1, fn _transfer, _key -> {:error, {:network, :timeout}} end)
      assert Payouts.pay(order.id) == "failed"

      # The transfer did go through: Stripe has it (the idempotency key long expired).
      stub(Udo.PaymentsMock, :list_transfers, fn _group ->
        {:ok, [%{id: "tr_9", amount: 1000, destination: "acct_1", reversed: false, metadata: %{"kind" => "payout"}}]}
      end)

      later = DateTime.add(DateTime.utc_now(), 3 * 86_400)
      assert Payouts.retry_due(later) == 1
      assert %Order{payout_status: "paid", transfer_id: "tr_9"} = Repo.get!(Order, order.id)
    end

    test "a payout another run is sending is left alone", ctx do
      started = DateTime.utc_now() |> DateTime.to_iso8601()
      order = finished!(ctx, payout_status: "processing", payout_details: %{"started_at" => started})

      assert Payouts.pay(order.id) == :skipped
      assert Repo.get!(Order, order.id).payout_status == "processing"
    end

    test "no Stripe account: waits; once the bank is ready the hourly check pays it", ctx do
      order = finished!(ctx)
      stripe_ready()

      assert Payouts.pay(order.id) == "waiting_for_account"

      connect!(ctx.worker)
      expect(Udo.PaymentsMock, :create_transfer, fn _transfer, _key -> {:ok, %{id: "tr_2", amount: 1000}} end)
      assert Payouts.retry_waiting() == 1
      assert Repo.get!(Order, order.id).payout_status == "paid"
    end

    test "charged less than the pay: pays what Stripe allows and asks for review", ctx do
      order = finished!(ctx)
      connect!(ctx.worker)
      stripe_ready(600)

      expect(Udo.PaymentsMock, :create_transfer, fn %{amount_cents: 600}, _key -> {:ok, %{id: "tr_3", amount: 600}} end)

      log = capture_log(fn -> assert Payouts.pay(order.id) == "needs_review" end)
      assert log =~ "top up"

      order = Repo.get!(Order, order.id)
      assert order.transfer_id == "tr_3"
      assert order.payout_details["short_cents"] == 400
    end

    test "refunded before the payout: review on the automatic path; Pay now pays from what's left", ctx do
      order = finished!(ctx, payment_status: "refunded")
      connect!(ctx.worker)
      stripe_ready(5_000)

      capture_log(fn -> assert Payouts.pay(order.id) == "needs_review" end)

      stub(Udo.PaymentsMock, :list_refunds, fn _intent -> {:ok, [%{id: "re_1", amount: 4_500, status: "succeeded", created: 0, metadata: %{}}]} end)
      expect(Udo.PaymentsMock, :create_transfer, fn %{amount_cents: 500}, _key -> {:ok, %{id: "tr_4", amount: 500}} end)

      capture_log(fn -> assert {:ok, "needs_review"} = Payouts.pay_now(order.id, ctx.admin, "Customer complained, pay anyway", token()) end)
      assert Repo.get!(Order, order.id).payout_details["short_cents"] == 500
    end

    test "Stripe errors wait longer each time, then ask for review", ctx do
      order = finished!(ctx)
      connect!(ctx.worker)
      stripe_ready()
      stub(Udo.PaymentsMock, :create_transfer, fn _transfer, _key -> {:error, {:network, :timeout}} end)

      capture_log(fn ->
        Enum.reduce(1..6, DateTime.utc_now(), fn _, now ->
          Payouts.pay(order.id, now)
          DateTime.add(now, 86_400)
        end)
      end)

      order = Repo.get!(Order, order.id)
      assert order.payout_status == "needs_review"
      assert order.payout_details["attempts"] == 6
    end

    test "orders finished before payouts existed are never paid", ctx do
      finished!(ctx, payout_status: nil, worker_pay_cents: nil)
      assert Payouts.retry_due() == 0
    end
  end

  describe "auto-pay switch, hold window, new-worker trial" do
    # Delivers a real order (claimed, picked, charged) with or without a photo.
    defp deliver!(ctx, opts) do
      order =
        order!(ctx.customer)
        |> Order.pick_changeset(%{payment_status: "authorized"})
        |> Ecto.Changeset.change(payment_intent_id: "pi_" <> Ecto.UUID.generate(), authorized_cents: Udo.Payments.hold_cents("13.16"))
        |> Repo.update!()

      {:ok, order} = Picking.claim(order.id, ctx.worker)

      order =
        Enum.reduce([{"Milk", %{}}, {"Bread", %{}}, {"Bananas", %{"weight" => "2"}}], order, fn {name, extra}, order ->
          line = line(order, name)
          params = Map.merge(%{"status" => "found", "base_version" => line["version"]}, extra)
          {:ok, order} = Picking.update_item(order.id, ctx.worker, line["line_id"], params)
          order
        end)

      {:ok, _} = Picking.complete(order.id, ctx.worker)
      {:ok, order} = Picking.deliver(order.id, ctx.worker, opts)
      order
    end

    @photo "https://r2.test/Deliveries/delivery_1.jpeg"

    test "switch OFF (launch): the pay is saved on hold and the sweeper never pays it", ctx do
      order = deliver!(ctx, proof: true, photo_url: @photo)

      assert order.payout_status == "on_hold"
      assert order.worker_pay_cents == 950
      assert [%MoneyEvent{actor: "system", details: %{"why" => "autopay_off"}}] = events(order, "payout_on_hold")
      assert Payouts.retry_due(DateTime.add(DateTime.utc_now(), 86_400)) == 0
      assert Repo.get!(Order, order.id).payout_status == "on_hold"
    end

    test "switch ON: a delivery with a photo is paid; without a photo it's held", ctx do
      :ok = Payouts.set_autopay(true, ctx.admin)

      with_photo = deliver!(ctx, proof: true, photo_url: @photo)
      # No Stripe account yet: it waits for the bank (it wasn't held).
      assert Repo.get!(Order, with_photo.id).payout_status == "waiting_for_account"

      no_photo = deliver!(ctx, proof: true, no_photo_reason: "camera_broken")
      assert no_photo.payout_status == "on_hold"
      assert [%{details: %{"why" => "no_photo"}}] = events(no_photo, "payout_on_hold")
    end

    test "turning the switch ON never pays orders already on hold", ctx do
      order = finished!(ctx, payout_status: "on_hold")
      connect!(ctx.worker)
      stripe_ready()

      :ok = Payouts.set_autopay(true, ctx.admin)
      assert Payouts.retry_due() == 0
      assert Repo.get!(Order, order.id).payout_status == "on_hold"
    end

    test "every settings change is a history row (ON then OFF keeps both)", ctx do
      :ok = Payouts.set_autopay(true, ctx.admin)
      :ok = Payouts.set_autopay(false, ctx.admin)
      :ok = Payouts.set_number("payout_hold_hours", "12", ctx.admin)
      assert {:error, _} = Payouts.set_number("payout_hold_hours", "9999", ctx.admin)

      changes = Payouts.setting_changes() |> Enum.map(& &1.details)

      assert length(changes) == 3
      assert %{"setting" => "worker_autopay", "old" => false, "new" => true} in changes
      assert %{"setting" => "worker_autopay", "old" => true, "new" => false} in changes
      assert %{"setting" => "payout_hold_hours", "old" => 0, "new" => 12} in changes

      assert SiteVariables.payout_settings().hold_hours == 12
    end

    test "the hold window counts from when the order finished", ctx do
      :ok = Payouts.set_number("payout_hold_hours", "2", ctx.admin)
      connect!(ctx.worker)
      stripe_ready()
      stub(Udo.PaymentsMock, :create_transfer, fn _t, _k -> {:ok, %{id: "tr_" <> Ecto.UUID.generate(), amount: 1000}} end)

      one_hour_ago = DateTime.add(DateTime.utc_now(), -3600) |> DateTime.to_iso8601()
      three_hours_ago = DateTime.add(DateTime.utc_now(), -3 * 3600) |> DateTime.to_iso8601()
      fresh = finished!(ctx, payout_details: %{"finished_at" => one_hour_ago})
      old = finished!(ctx, payout_details: %{"finished_at" => three_hours_ago})

      assert Payouts.retry_due() == 1
      assert Repo.get!(Order, old.id).payout_status == "paid"
      assert Repo.get!(Order, fresh.id).payout_status == "pending"
    end

    test "a new worker's first jobs are held even with auto-pay ON (late cancels count too)", ctx do
      :ok = Payouts.set_autopay(true, ctx.admin)
      :ok = Payouts.set_number("new_worker_held_jobs", "2", ctx.admin)
      # One earlier job with a payout: a late cancel.
      finished!(ctx, status: "cancelled", payout_status: "paid")

      order = deliver!(ctx, proof: true, photo_url: @photo)
      assert order.payout_status == "on_hold"
      assert [%{details: %{"why" => "new_worker"}}] = events(order, "payout_on_hold")
    end
  end

  describe "admin actions" do
    test "Approve pays once; the same box twice does nothing, another admin finds it moved", ctx do
      order = finished!(ctx, payout_status: "on_hold")
      connect!(ctx.worker)
      stripe_ready()
      expect(Udo.PaymentsMock, :create_transfer, 1, fn _t, _k -> {:ok, %{id: "tr_5", amount: 1000}} end)

      box = token()
      assert {:ok, "paid"} = Payouts.approve(order.id, ctx.admin, "Checked the photo", box)
      assert {:error, _} = Payouts.approve(order.id, ctx.admin, "Checked the photo", box)
      assert {:error, {:not_in, "paid"}} = Payouts.approve(order.id, ctx.admin, "Again", token())

      assert [%MoneyEvent{type: "approve", reason: "Checked the photo", result: "ok"}] = events(order, "approve")
    end

    test "a reason is required", ctx do
      order = finished!(ctx, payout_status: "on_hold")
      assert {:error, :reason_required} = Payouts.approve(order.id, ctx.admin, "  ", token())
      assert Repo.get!(Order, order.id).payout_status == "on_hold"
    end

    test "Mark resolved closes it with the note", ctx do
      order = finished!(ctx, payout_status: "needs_review")
      assert {:ok, "resolved"} = Payouts.resolve(order.id, ctx.admin, "Paid by hand in Stripe", token())
      assert Repo.get!(Order, order.id).payout_status == "resolved"
    end

    test "take-back above the worker's Stripe balance is refused before anything is sent", ctx do
      order = finished!(ctx, payout_status: "paid", transfer_id: "tr_6")
      connect!(ctx.worker)
      stub(Udo.PaymentsMock, :account_balance, fn "acct_1" -> {:ok, %{available_cents: 200, pending_cents: 100}} end)

      assert {:error, {:low_worker_balance, 300}} = Payouts.take_back(order.id, 500, ctx.admin, "Wrong order", token())
      assert events(order, "take_back") == []

      expect(Udo.PaymentsMock, :reverse_transfer, fn "tr_6", 300, key, %{"event_id" => _} ->
        assert key =~ "reverse:#{order.id}:"
        {:ok, %{id: "trr_1", amount: 300}}
      end)

      assert {:ok, _} = Payouts.take_back(order.id, 300, ctx.admin, "Wrong order", token())
      assert [%MoneyEvent{stripe_id: "trr_1", result: "ok", cents: 300}] = events(order, "take_back")
    end

    test "top-up above U-DO's Stripe balance is refused", ctx do
      order = finished!(ctx, payout_status: "paid", transfer_id: "tr_7")
      connect!(ctx.worker)
      stub(Udo.PaymentsMock, :account_balance, fn nil -> {:ok, %{available_cents: 100, pending_cents: 0}} end)

      assert {:error, {:low_balance, 100}} = Payouts.top_up(order.id, 500, ctx.admin, "Long wait", token())
      assert events(order, "top_up") == []
    end

    test "a customer refund never touches the worker's payout, and can't go over the charge", ctx do
      order = finished!(ctx, payout_status: "paid", transfer_id: "tr_8")
      stub(Udo.PaymentsMock, :list_refunds, fn _ -> {:ok, []} end)

      assert {:error, {:over_charge, 1316}} = Payouts.refund_customer(order.id, 2_000, ctx.admin, "Cold food", token())

      expect(Udo.PaymentsMock, :refund, fn _intent, 500, key, %{"event_id" => _} ->
        assert key =~ "refund:#{order.id}:"
        {:ok, %{"id" => "re_2", "amount" => 500}}
      end)

      assert {:ok, _} = Payouts.refund_customer(order.id, 500, ctx.admin, "Cold food", token())
      assert %Order{payout_status: "paid", transfer_id: "tr_8"} = Repo.get!(Order, order.id)
    end
  end

  describe "history" do
    test "rows can't be deleted or changed; only an empty Stripe answer is filled once", ctx do
      order = finished!(ctx)
      row = Repo.insert!(%MoneyEvent{order_id: order.id, type: "refund", actor: ctx.admin.id, cents: 100, reason: "x"})

      assert_raise Postgrex.Error, fn -> Repo.delete!(row) end
      assert_raise Postgrex.Error, fn -> Repo.update_all(from(e in MoneyEvent, where: e.id == ^row.id), set: [cents: 999]) end

      assert {1, _} = Repo.update_all(from(e in MoneyEvent, where: e.id == ^row.id), set: [stripe_id: "re_1", result: "ok"])
      assert_raise Postgrex.Error, fn -> Repo.update_all(from(e in MoneyEvent, where: e.id == ^row.id), set: [result: "changed"]) end
    end

    test "Check Stripe fills a row whose answer was lost: found, or never sent", ctx do
      order = finished!(ctx)
      found = Repo.insert!(%MoneyEvent{order_id: order.id, type: "refund", actor: ctx.admin.id, cents: 100, reason: "x", token: token()})
      missing = Repo.insert!(%MoneyEvent{order_id: order.id, type: "refund", actor: ctx.admin.id, cents: 100, reason: "y", token: token()})

      stub(Udo.PaymentsMock, :list_refunds, fn _ ->
        {:ok, [%{id: "re_found", amount: 100, status: "succeeded", created: 0, metadata: %{"event_id" => found.id}}]}
      end)

      assert {:ok, "ok"} = Payouts.check_stripe(found.id)
      assert %MoneyEvent{stripe_id: "re_found", result: "ok"} = Repo.get!(MoneyEvent, found.id)

      assert {:error, :too_soon} = Payouts.check_stripe(missing.id)
      assert {:ok, "not_sent"} = Payouts.check_stripe(missing.id, DateTime.add(DateTime.utc_now(), 3600))
      assert {:error, :already_checked} = Payouts.check_stripe(missing.id)
    end
  end

  describe "late cancel and customer cancel" do
    test "an admin cancel after shopping keeps the charge and the worker is paid (no photo hold)", ctx do
      :ok = Payouts.set_autopay(true, ctx.admin)
      order = finished!(ctx, status: "picked", payout_status: nil, worker_pay_cents: nil, delivered_at: nil)
      stub(Udo.PaymentsMock, :cancel_intent, fn _, _ -> flunk("the charge must stay") end)

      assert {:ok, order} = Picking.admin_set_status(order.id, "cancelled", ctx.admin, notify: false, reason: "Customer not home")
      assert order.status == "cancelled"
      assert order.payout_status in ["pending", "waiting_for_account"]
      assert order.worker_pay_cents == 950
    end

    test "a late cancel while the card is only held is refused", ctx do
      order = finished!(ctx, status: "picked", payment_status: "authorized", payout_status: nil, worker_pay_cents: nil)
      assert {:error, :not_charged_yet} = Picking.admin_set_status(order.id, "cancelled", ctx.admin, notify: false)
    end

    test "the customer can cancel only before a driver has it, and not once the restaurant has it", ctx do
      open = order!(ctx.customer)
      assert Picking.can_cancel?(open)

      {:ok, claimed} = Picking.claim(open.id, ctx.worker)
      refute Picking.can_cancel?(claimed)
      assert Picking.cancel_blocked_reason(claimed) == "driver_assigned"
      assert {:error, {:cannot_cancel, _}} = Picking.customer_cancel(claimed.id, ctx.customer)

      at_restaurant = order!(ctx.customer) |> Ecto.Changeset.change(restaurant_ordered_at: DateTime.truncate(DateTime.utc_now(), :second)) |> Repo.update!()
      refute Picking.can_cancel?(at_restaurant)
      assert Picking.cancel_blocked_reason(at_restaurant) == "restaurant_started"

      done = finished!(ctx)
      refute Picking.can_cancel?(done)
    end

    test "orders with money records can't be deleted; mock orders still can", ctx do
      paid = finished!(ctx)
      assert Udo.Admin.AdminOrders.delete_order(paid.id) == {:error, :has_money_records}

      mock = order!(ctx.customer)
      assert Udo.Admin.AdminOrders.delete_order(mock.id) == :ok
    end
  end

  describe "earnings" do
    test "today and this week in New York time; a 9:30 pm job counts as today", ctx do
      # Friday 9:30 pm in New York = Saturday 01:30 UTC.
      evening = ~U[2026-10-17 01:30:00Z]
      finished!(ctx, worker_pay_cents: 1200, payout_details: %{"finished_at" => DateTime.to_iso8601(evening)})
      # Last week.
      finished!(ctx, worker_pay_cents: 500, payout_details: %{"finished_at" => "2026-10-08T15:00:00Z"})

      e = Payouts.earnings(ctx.worker.id, now: ~U[2026-10-17 02:00:00Z], pay_waiting: :sync)
      assert e.earned.today_cents == 1200
      assert e.earned.week_cents == 1200
      assert e.earned.all_time_cents == 1700
      assert e.payouts_ready == false
      assert Enum.all?(e.jobs, &(&1.status_label == "On its way"))
    end
  end

  describe "delivery photos" do
    test "a private photo link opens only with a fresh token for that photo" do
      url = Udo.Upload.UploadImage.signed_photo_url(UdoWeb.Endpoint.url() <> "/api/v1/delivery_photos/Deliveries/a.jpeg")
      assert url =~ "?t="
      assert Udo.Upload.UploadImage.stored_photo_url(url) == UdoWeb.Endpoint.url() <> "/api/v1/delivery_photos/Deliveries/a.jpeg"

      token = url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query() |> Map.fetch!("t")
      assert {:error, :bad_token} = Udo.Upload.UploadImage.fetch_delivery_photo("Deliveries/b.jpeg", token)
      assert {:error, :invalid} = Udo.Upload.UploadImage.fetch_delivery_photo("Deliveries/a.jpeg", "nope")

      # Public photos (before the private bucket) are given as they are.
      assert Udo.Upload.UploadImage.signed_photo_url("https://r2.test/Deliveries/x.jpeg") == "https://r2.test/Deliveries/x.jpeg"
    end
  end
end
