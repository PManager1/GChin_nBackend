defmodule Udo.PaymentsTaxCheckoutTest do
  # Tax always comes from Stripe Tax: no answer, no hold and no order; at "picked", no answer,
  # no charge ("tax pending"). Stripe is the Mox processor (the fake answer from DataCase unless
  # a test expects otherwise).
  use Udo.DataCase, async: true

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{Metadata, Payments, Picking, Repo}
  alias Udo.Orders.Order
  alias Udo.Payments.{Checkout, Tax}
  alias Udo.Picking.Totals

  setup :verify_on_exit!

  @white_house %{line1: "1600 Pennsylvania Ave NW", city: "Washington", state: "DC", postal_code: "20500", country: "US"}

  defp intent(attrs) do
    Map.merge(%{id: "pi_1", status: "requires_capture", amount: 0, amount_received: 0, client_secret: "pi_1_secret",
                created: System.os_time(:second), metadata: %{}}, attrs)
  end

  defp calc(attrs \\ %{}),
    do: Map.merge(%{id: "taxcalc_1", tax_cents: 64, shipping_tax_cents: 30, expires_at: 1_900_000_000, breakdown: []}, attrs)

  describe "checkout" do
    setup do
      Udo.ZoneFixtures.dc_polygon!()
      Udo.ZoneFixtures.stub_google()
      user = user!()
      Udo.ZoneFixtures.legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500, USA")

      attrs = %{
        "brand_id" => "brand-1",
        "brand_name" => "Store",
        "server_pricing" => true,
        "tip" => "1.00",
        "delivery_address" => %{"street" => "1600 Pennsylvania Ave NW"},
        "items_snapshot" => [Udo.Picking.Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 2})],
        # The tax the customer saw (calc/1's 64¢): the hold's tax gate.
        "shown_tax_cents" => 64
      }

      {:ok, user: user, attrs: attrs}
    end

    # Holds the card; returns the cents and the metadata kept on the hold.
    defp hold!(user, attrs) do
      test_pid = self()

      expect(Udo.PaymentsMock, :create_intent, fn cents, meta, [] ->
        send(test_pid, {:hold, cents, meta})
        {:ok, intent(%{status: "requires_payment_method", amount: cents, metadata: meta})}
      end)

      assert {:ok, _} = Checkout.start(user, attrs)
      assert_received {:hold, cents, meta}
      {cents, meta}
    end

    defp place!(user, attrs, cents, meta) do
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, intent(%{amount: cents, metadata: meta})} end)
      assert {:ok, %Order{} = order} = Checkout.place_order(user, attrs, "pi_1")
      Repo.get!(Order, order.id)
    end

    test "the hold is taxed by Stripe at the customer's address and carries the tax in a few short values",
         %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn request, opts ->
        assert request.address == @white_house
        assert Enum.map(request.lines, & &1.ref) == ["item-0", "service_fee"]
        assert request.shipping.amount_cents == 500
        assert opts[:timeout] == 5_000
        {:ok, calc()}
      end)

      {cents, meta} = hold!(user, attrs)

      # 6.98 + Stripe's 0.64 + 5.00 + 1.50 + tip 1.00 = 15.12
      assert cents == Payments.hold_cents("15.12")
      assert %{"tax_source" => "stripe", "tax_cents" => "64", "tax_calc" => "taxcalc_1", "tax_ship" => "30"} = meta
      assert Enum.all?(meta, fn {_k, v} -> String.length(v) <= 500 end)
    end

    test "the order is placed with the hold's tax (no new calculation) and keeps what picking needs",
         %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc()} end)
      {cents, meta} = hold!(user, attrs)

      expect(Udo.PaymentsMock, :tax_line_items, fn "taxcalc_1", _opts ->
        {:ok, [%{ref: "item-0", amount_cents: 698, tax_cents: 25}, %{ref: "service_fee", amount_cents: 150, tax_cents: 9}]}
      end)

      order = place!(user, attrs, cents, meta)

      assert Decimal.equal?(order.tax, "0.64")
      assert Decimal.equal?(order.total_amount, "15.12")
      assert [%{"tax_ref" => "item-0"}] = order.items_snapshot

      assert order.tax_details == %{
               "source" => "stripe",
               "calculation_id" => "taxcalc_1",
               "tax_cents" => 64,
               "subtotal_cents" => 698,
               "address" => %{"line1" => "1600 Pennsylvania Ave NW", "city" => "Washington", "state" => "DC",
                              "postal_code" => "20500", "country" => "US"},
               "line_taxes" => [
                 %{"ref" => "item-0", "amount_cents" => 698, "tax_cents" => 25},
                 %{"ref" => "service_fee", "amount_cents" => 150, "tax_cents" => 9},
                 %{"ref" => "delivery_fee", "tax_cents" => 30}
               ]
             }
    end

    test "if the line taxes can't be read, the order is still placed with Stripe's tax, without them",
         %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc()} end)
      {cents, meta} = hold!(user, attrs)

      expect(Udo.PaymentsMock, :tax_line_items, fn _, _ -> {:error, {:network, :timeout}} end)
      order = place!(user, attrs, cents, meta)

      assert order.tax_details["line_taxes"] == []
      assert Decimal.equal?(order.tax, "0.64")
    end

    test "Stripe times out at the hold: no PaymentIntent is created and no order exists", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)

      assert Checkout.start(user, attrs) == {:error, :tax_unavailable}
      assert Repo.aggregate(Order, :count) == 0
      assert UdoWeb.Api.PaymentErrors.message(:tax_unavailable) == "We can't calculate tax right now. Please try again in a minute."
    end

    test "a bad address (Stripe can't place it) and no address (no state and ZIP) block the hold too",
         %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)

      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, :bad_address} end)
      assert Checkout.start(user, attrs) == {:error, :bad_address}

      other = user!()
      Udo.ZoneFixtures.legacy_address!(other, "1600 Pennsylvania Ave NW, Washington")
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no call without a ZIP") end)
      assert Checkout.start(other, attrs) == {:error, :no_address}

      assert Repo.aggregate(Order, :count) == 0
    end

    test "Stripe errors at place_order: no order, nothing charged", %{user: user, attrs: attrs} do
      # Reading the hold fails (Stripe down): refused; the release can't read it either.
      expect(Udo.PaymentsMock, :retrieve_intent, 2, fn "pi_1" -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("never charged") end)

      assert {:error, {:payment_unavailable, _}} = Checkout.place_order(user, attrs, "pi_1")
      assert Repo.aggregate(Order, :count) == 0
    end

    test "a hold without Stripe's tax on it is refused and released, never priced with a default",
         %{user: user, attrs: attrs} do
      good = %{"user_id" => user.id, "tax_source" => "stripe", "tax_cents" => "56", "tax_calc" => "taxcalc_1", "tax_ship" => "0"}

      broken = [
        Map.delete(good, "tax_cents"),
        Map.delete(good, "tax_calc"),
        Map.delete(good, "tax_source"),
        Map.delete(good, "tax_ship"),
        %{good | "tax_cents" => "abc"},
        %{good | "tax_cents" => "-5"},
        %{good | "tax_calc" => "nope"},
        %{good | "tax_source" => "fixed"},
        # A hold from before Stripe Tax: nothing about tax at all.
        %{"user_id" => user.id}
      ]

      for meta <- broken do
        held = intent(%{amount: Payments.hold_cents("14.04"), metadata: meta})
        stub(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
        expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", _key -> {:ok, %{held | status: "canceled"}} end)
        expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no new calculation") end)

        assert Checkout.place_order(user, attrs, "pi_1") == {:error, :hold_without_tax}
      end

      assert Repo.aggregate(Order, :count) == 0
      assert UdoWeb.Api.PaymentErrors.message(:hold_without_tax) =~ "check out again"
    end

    test "the checkout page's quote is the hold's tax: one calculation for both", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc()} end)

      assert {:ok, %{tax: tax, total: total}} = Checkout.quote(user, attrs)
      assert Decimal.equal?(tax, "0.64")

      {cents, _meta} = hold!(user, attrs)
      assert cents == Payments.hold_cents(total)
    end

    test "pickup is taxed at the store branch; a branch with no ZIP can't be taxed", %{user: user, attrs: attrs} do
      store = mock_store!("restaurant")

      Repo.update_all(from(l in Udo.Brands.BrandLocation, where: l.brand_id == ^store.id),
        set: [address: "650 W Baltimore St", city: "Baltimore", state: "MD", zip_code: "21201"]
      )

      pickup = Map.merge(attrs, %{"brand_id" => store.id, "delivery_mode" => "pickup"})

      expect(Udo.PaymentsMock, :calculate_tax, fn request, _ ->
        assert request.address == %{line1: "650 W Baltimore St", city: "Baltimore", state: "MD", postal_code: "21201", country: "US"}
        assert request.shipping.amount_cents == 0
        {:ok, calc(%{shipping_tax_cents: 0})}
      end)

      hold!(user, pickup)

      Repo.update_all(from(l in Udo.Brands.BrandLocation, where: l.brand_id == ^store.id), set: [zip_code: nil])
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no call") end)
      assert Checkout.start(user, pickup) == {:error, :no_address}
    end

    test "paused: quote, hold and order are refused, no Stripe call; an existing hold is released", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc()} end)
      {cents, meta} = hold!(user, attrs)

      :ok = Tax.set_switch("checkout_paused", true, admin!())
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no Stripe call while paused") end)
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold while paused") end)

      assert Checkout.quote(user, attrs) == {:error, :paused}
      assert Checkout.start(user, attrs) == {:error, :paused}

      held = intent(%{amount: cents, metadata: meta})
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_1" -> {:ok, held} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_1", "cancel:pi:pi_1" -> {:ok, %{held | status: "canceled"}} end)

      assert Checkout.place_order(user, attrs, "pi_1") == {:error, :paused}
      assert Repo.aggregate(Order, :count) == 0
    end

    test "the tax gate: a hold without the shown tax is asked to update (strict check on); another tax gets the new price", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc()} end)
      expect(Udo.PaymentsMock, :create_intent, 0, fn _, _, _ -> flunk("no hold") end)
      :ok = Tax.set_switch("tax_check_strict", true, admin!())

      assert Checkout.start(user, Map.delete(attrs, "shown_tax_cents")) == {:error, :update_app}
      assert {:error, {:price_changed, %{tax_result: %{tax_cents: 64}, tax_quote: quote}}} = Checkout.start(user, %{attrs | "shown_tax_cents" => 80})
      assert is_binary(quote)
    end

    test "a client can't send its own tax details (a \"mock\" source would mean $0)", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc()} end)
      sneaky = Map.put(attrs, "tax_details", %{"source" => "mock", "tax_cents" => 0})
      {cents, meta} = hold!(user, sneaky)

      expect(Udo.PaymentsMock, :tax_line_items, fn _, _ -> {:ok, []} end)
      order = place!(user, sneaky, cents, meta)
      assert order.tax_details["source"] == "stripe"
      assert Decimal.equal?(order.tax, "0.64")
    end

    test "only calls that reach Stripe count toward the hourly limits (a cached answer is free)", %{user: user, attrs: attrs} do
      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc()} end)
      assert {:ok, _} = Checkout.quote(user, attrs)
      assert {:ok, _} = Checkout.quote(user, attrs)

      hour = "tax_limit:" <> String.slice(DateTime.to_iso8601(DateTime.utc_now()), 0, 13)
      assert Repo.get!(Metadata, hour).data["u:#{user.id}"] == 1
    end

    test "tax address: the saved address the order goes to, else the text an old app sent", %{user: user} do
      assert Checkout.tax_address(user.id, %{}) == @white_house

      assert Checkout.tax_address(nil, %{"delivery_address" => %{"street" => "123 Main St", "cityStateZip" => "Silver Spring, MD 20910"}}) ==
               %{line1: "123 Main St", city: "Silver Spring", state: "MD", postal_code: "20910", country: "US"}

      assert Checkout.tax_address(nil, %{"delivery_address" => %{"street" => "123 Main St"}}) == nil
    end
  end

  test "the one-line address text: Google's format, units, lowercase state, ZIP+4; nil without state and ZIP" do
    assert Udo.Addresses.tax_address("1600 Pennsylvania Ave NW, Washington, DC 20500, USA") == @white_house

    assert Udo.Addresses.tax_address("123 Main St, Apt 2, Silver Spring, md 20910-1234, United States") ==
             %{line1: "123 Main St, Apt 2", city: "Silver Spring", state: "MD", postal_code: "20910-1234", country: "US"}

    assert Udo.Addresses.tax_address("1600 Pennsylvania Ave NW, Washington") == nil
    assert Udo.Addresses.tax_address("") == nil
    assert Udo.Addresses.tax_address(nil) == nil
  end

  describe "picking" do
    setup do
      customer = user!()
      worker = provider!()

      # The fixture: 9.41 of items, Stripe's 0.75, fees 3.00 → 13.16; held at exactly 13.16.
      order =
        order!(customer)
        |> Order.pick_changeset(%{payment_status: "authorized"})
        |> Ecto.Changeset.change(payment_intent_id: "pi_1", authorized_cents: Payments.cents("13.16"))
        |> Repo.update!()

      {:ok, order} = Picking.claim(order.id, worker)
      {:ok, customer: customer, worker: worker, order: order}
    end

    defp pick_all(order, worker) do
      Enum.reduce([{"Milk", %{}}, {"Bread", %{}}, {"Bananas", %{"weight" => "2"}}], order, fn {name, extra}, order ->
        line = line(order, name)
        params = Map.merge(%{"status" => "found", "base_version" => line["version"]}, extra)
        {:ok, order} = Picking.update_item(order.id, worker, line["line_id"], params)
        order
      end)
    end

    test "\"picked\" asks Stripe again (no cache) at the order's own address and charges Stripe's total", ctx do
      order = pick_all(ctx.order, ctx.worker)

      expect(Udo.PaymentsMock, :calculate_tax, fn request, _opts ->
        assert request.address == @white_house
        {:ok, calc(%{id: "taxcalc_final", tax_cents: 75, shipping_tax_cents: 0})}
      end)

      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _key -> {:ok, %{id: "pi_1", status: "succeeded"}} end)

      assert {:ok, picked} = Picking.complete(order.id, ctx.worker)
      picked = Repo.get!(Order, picked.id)

      assert picked.status == "picked"
      assert picked.payment_status == "captured"
      assert Decimal.equal?(picked.tax, "0.75")
      assert %{"final_calculation_id" => "taxcalc_final", "final_tax_cents" => 75, "capture_cents" => 1316, "uncovered_cents" => 0,
               "expires_at" => 1_900_000_000} = picked.tax_details
      refute Picking.tax_pending?(picked)
    end

    test "Stripe down at \"picked\": picked, nothing charged, one alert; the retry charges once Stripe answers", ctx do
      order = pick_all(ctx.order, ctx.worker)

      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("nothing is charged while tax is pending") end)

      log = ExUnit.CaptureLog.capture_log(fn -> assert {:ok, _} = Picking.complete(order.id, ctx.worker) end)

      pending = Repo.get!(Order, order.id)
      assert pending.status == "picked"
      assert pending.payment_status == "authorized"
      assert Picking.tax_pending?(pending)
      assert pending.tax_details["pending_reason"] == "tax_unavailable"
      assert Payments.capture(pending) == {:error, :tax_pending}
      assert log =~ "orders can't be charged"
      assert Repo.get(Metadata, "tax_incident")
      assert Udo.Payments.Tax.waiting_count() == 1
      assert pending.tax_details["todo"] == "final_tax"

      # The customer's screens say "being finalized", not a number.
      assert UdoWeb.Api.OrderJSON.show(%{order: pending}).data.tax_pending == true

      # Stripe answers on the retry (the sweeper or the admin button): final tax, then the charge.
      verify!()
      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _key -> {:ok, %{id: "pi_1", status: "succeeded"}} end)
      assert {:ok, _} = Picking.retry_tax(order.id)

      done = Repo.get!(Order, order.id)
      refute Picking.tax_pending?(done)
      assert done.payment_status == "captured"

      # Nothing pending anymore: the incident ends.
      assert Udo.Payments.Tax.check_incident() == :ok
      refute Repo.get(Metadata, "tax_incident")
    end

    test "a second order going pending in the same incident doesn't alert again", ctx do
      first = ExUnit.CaptureLog.capture_log(fn -> Udo.Payments.Tax.went_waiting(ctx.order) end)
      again = ExUnit.CaptureLog.capture_log(fn -> Udo.Payments.Tax.went_waiting(ctx.order) end)

      assert first =~ "orders can't be charged"
      refute again =~ "orders can't be charged"
    end

    test "a retry while Stripe is still down leaves the order pending, never guessed", ctx do
      order = pick_all(ctx.order, ctx.worker)
      stub(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:error, {:network, :timeout}} end)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("never charged") end)

      ExUnit.CaptureLog.capture_log(fn -> {:ok, _} = Picking.complete(order.id, ctx.worker) end)
      assert {:error, :tax_unavailable} = Picking.retry_tax(order.id)
      assert Picking.tax_pending?(Repo.get!(Order, order.id))
    end

    test "Stripe's tax puts the total over the hold: the hold is captured and the gap is recorded", ctx do
      order = pick_all(ctx.order, ctx.worker)

      # 0.25 more tax than the estimate: 13.41 against a 13.16 hold.
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc(%{tax_cents: 100, shipping_tax_cents: 0})} end)
      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _key -> {:ok, %{id: "pi_1", status: "succeeded"}} end)

      assert {:ok, _} = Picking.complete(order.id, ctx.worker)
      picked = Repo.get!(Order, order.id)

      assert Decimal.equal?(picked.total_amount, "13.41")
      assert %{"capture_cents" => 1316, "uncovered_cents" => 25} = picked.tax_details
    end

    test "an order placed before Stripe Tax gets a fresh Stripe calculation at \"picked\", at its delivery address", ctx do
      Udo.ZoneFixtures.legacy_address!(ctx.customer, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      Repo.update_all(from(o in Order, where: o.id == ^ctx.order.id), set: [tax_details: nil])
      order = pick_all(Repo.get!(Order, ctx.order.id), ctx.worker)

      expect(Udo.PaymentsMock, :calculate_tax, fn request, _ ->
        assert request.address == @white_house
        {:ok, calc(%{tax_cents: 75, shipping_tax_cents: 0})}
      end)

      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _key -> {:ok, %{id: "pi_1", status: "succeeded"}} end)

      assert {:ok, _} = Picking.complete(order.id, ctx.worker)
      assert %{"source" => "legacy", "final_tax_cents" => 75} = Repo.get!(Order, order.id).tax_details
    end
  end

  describe "tax jobs (Udo.Payments.Tax)" do
    setup do
      customer = user!()
      worker = provider!()

      # The fixture order, taxed by Stripe at checkout at 0.75 (its calculation is "taxcalc_fixture").
      order =
        order!(customer, %{tax_details: Udo.DataCase.stripe_tax_details(%{"tax_cents" => 75, "subtotal_cents" => 941})})
        |> Order.pick_changeset(%{payment_status: "authorized"})
        |> Ecto.Changeset.change(payment_intent_id: "pi_1", authorized_cents: Payments.cents("13.16"))
        |> Repo.update!()

      {:ok, order} = Picking.claim(order.id, worker)
      {:ok, customer: customer, worker: worker, admin: admin!(), order: order}
    end

    # Picked with no final Stripe answer (`error`): the order waits.
    defp waiting!(ctx, error \\ {:error, {:network, :timeout}}) do
      order = pick_all(ctx.order, ctx.worker)
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> error end)
      ExUnit.CaptureLog.capture_log(fn -> {:ok, _} = Picking.complete(order.id, ctx.worker) end)
      Repo.get!(Order, order.id)
    end

    defp captured_ok, do: {:ok, %{id: "pi_1", status: "succeeded"}}

    defp next_try(order_id) do
      %{rows: [[at]]} = Repo.query!("SELECT (tax_details->>'next_try_at')::timestamptz FROM orders WHERE id = $1", [Ecto.UUID.dump!(order_id)])
      at
    end

    defp placed_days_ago!(order, days) do
      at = NaiveDateTime.utc_now() |> NaiveDateTime.add(-days * 86_400 - 60) |> NaiveDateTime.truncate(:second)
      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [inserted_at: at])
    end

    defp tick(now \\ DateTime.utc_now()), do: ExUnit.CaptureLog.capture_log(fn -> Tax.run(now) end)

    test "an address Stripe can't tax waits for an admin: the tax tick never asks Stripe for it", ctx do
      order = waiting!(ctx, {:error, :bad_address})
      assert order.tax_details["todo"] == "fix_address"
      assert Picking.tax_pending?(order)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("never retried") end)
      tick()
    end

    test "retries: due at once, then 5 min, 15 min, 1 hour, daily; two ticks at the same moment make one call", ctx do
      order = waiting!(ctx)
      refute order.tax_details["next_try_at"]

      now = DateTime.utc_now()
      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:error, {:network, :timeout}} end)
      tick(now)
      tick(now)
      assert DateTime.diff(next_try(order.id), now) == 300

      for {wait, next} <- [{300, 900}, {1200, 3600}, {4800, 86_400}] do
        at = DateTime.add(now, wait, :second)
        expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:error, {:network, :timeout}} end)
        tick(at)
        assert DateTime.diff(next_try(order.id), at) == next
      end

      assert Repo.get!(Order, order.id).tax_details["tries"] == 4
    end

    test "the claim adds its fields without overwriting one another writer set", ctx do
      order = waiting!(ctx)
      Repo.query!(~s(UPDATE orders SET tax_details = tax_details || '{"reversal_due": true}' WHERE id = $1), [Ecto.UUID.dump!(order.id)])

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:error, {:network, :timeout}} end)
      tick()

      d = Repo.get!(Order, order.id).tax_details
      assert d["reversal_due"] == true
      assert d["tries"] == 1
      assert d["todo"] == "final_tax"
    end

    test "once Stripe answers one order, the other waiting orders are asked on the next tick", ctx do
      order = waiting!(ctx)

      other = order!(ctx.customer)
      later = DateTime.utc_now() |> DateTime.add(86_400, :second) |> DateTime.to_iso8601()
      Repo.update_all(from(o in Order, where: o.id == ^other.id),
        set: [tax_details: Udo.DataCase.stripe_tax_details(%{"todo" => "final_tax", "next_try_at" => later})])

      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc(%{id: "taxcalc_final", tax_cents: 75, shipping_tax_cents: 0})} end)
      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _ -> captured_ok() end)
      assert {:ok, _} = Tax.retry_now(order.id)

      assert DateTime.compare(next_try(other.id), DateTime.utc_now()) != :gt
    end

    test "orders older than 100 days aren't asked again (the alert says so instead)", ctx do
      order = waiting!(ctx)
      placed_days_ago!(order, 101)
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("too old to retry") end)
      tick()
    end

    test "Stripe isn't asked when \"picked\" can't go through: a wrong worker, a repeat, an order not waiting", ctx do
      order = pick_all(ctx.order, ctx.worker)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("billed call for nothing") end)
      assert {:error, :not_your_order} = Picking.complete(order.id, provider!("Other"))

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc(%{tax_cents: 75, shipping_tax_cents: 0})} end)
      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _ -> captured_ok() end)
      assert {:ok, _} = Picking.complete(order.id, ctx.worker)

      # A second "done" tap and a retry on an order that isn't waiting: no call (the count stays 1).
      assert {:ok, _} = Picking.complete(order.id, ctx.worker)
      assert {:ok, _} = Picking.retry_tax(order.id)
    end

    test "paused at \"picked\": waits without asking Stripe or charging; unpaused, the next tick charges it", ctx do
      order = pick_all(ctx.order, ctx.worker)
      :ok = Tax.set_switch("checkout_paused", true, ctx.admin)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("no Stripe call while paused") end)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("nothing charged while paused") end)
      ExUnit.CaptureLog.capture_log(fn -> {:ok, _} = Picking.complete(order.id, ctx.worker) end)

      waiting = Repo.get!(Order, order.id)
      assert %{"todo" => "final_tax", "pending_reason" => "paused"} = waiting.tax_details
      tick()

      :ok = Tax.set_switch("checkout_paused", false, ctx.admin)
      expect(Udo.PaymentsMock, :calculate_tax, 1, fn _, _ -> {:ok, calc(%{tax_cents: 75, shipping_tax_cents: 0})} end)
      expect(Udo.PaymentsMock, :capture_intent, 1, fn "pi_1", 1316, _ -> captured_ok() end)
      tick()

      assert Repo.get!(Order, order.id).payment_status == "captured"
    end

    test "day 5 with no final answer: charged with the checkout tax, that calculation recorded, marked for review", ctx do
      order = waiting!(ctx)
      number = order.order_number

      placed_days_ago!(order, 4)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("not before day 5") end)
      assert Tax.charge_day5() == 0

      placed_days_ago!(order, 5)
      expect(Udo.PaymentsMock, :capture_intent, 1, fn "pi_1", 1316, _ -> captured_ok() end)
      expect(Udo.PaymentsMock, :record_tax, fn "taxcalc_fixture", ^number, "taxtx:" <> _ -> {:ok, %{id: "tax_day5"}} end)

      log = ExUnit.CaptureLog.capture_log(fn -> assert Tax.charge_day5() == 1 end)
      assert log =~ "charged with the checkout tax"

      done = Repo.get!(Order, order.id)
      assert done.payment_status == "captured"
      assert Decimal.equal?(done.tax, "0.75")
      assert %{"charged_with" => "checkout_tax", "review_due" => true, "final_tax_cents" => 75, "transaction_id" => "tax_day5",
               "transaction_total_cents" => 1316} = done.tax_details
      assert Enum.any?(done.final_adjustments, &(&1["type"] == "day5_checkout_tax"))
      refute Picking.tax_pending?(done)

      assert Tax.admin_summary().review == 1
      assert {:ok, _} = Tax.mark_reviewed(order.id, ctx.admin)
      assert Tax.admin_summary().review == 0
      assert %{"type" => "tax_reviewed", "by" => by} = List.last(Repo.get!(Order, order.id).final_adjustments)
      assert by == to_string(ctx.admin.id)
    end

    test "day 5 is stopped by its own switch, never charges an order from before Stripe Tax, and runs while paused", ctx do
      order = waiting!(ctx)
      placed_days_ago!(order, 5)

      :ok = Tax.set_switch("day5_stopped", true, ctx.admin)
      expect(Udo.PaymentsMock, :capture_intent, 0, fn _, _, _ -> flunk("day 5 stopped") end)
      assert Tax.charge_day5() == 0

      # Before Stripe Tax: no checkout calculation, so nothing to charge with.
      :ok = Tax.set_switch("day5_stopped", false, ctx.admin)
      legacy = Map.drop(order.tax_details, ["calculation_id"]) |> Map.put("source", "legacy")
      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [tax_details: legacy])
      assert Tax.charge_day5() == 0

      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [tax_details: order.tax_details])
      :ok = Tax.set_switch("checkout_paused", true, ctx.admin)
      expect(Udo.PaymentsMock, :capture_intent, 1, fn "pi_1", 1316, _ -> captured_ok() end)
      ExUnit.CaptureLog.capture_log(fn -> assert Tax.charge_day5() == 1 end)
    end

    test "2 days or less left on a waiting order's card hold: one louder alert", ctx do
      order = waiting!(ctx)
      placed_days_ago!(order, 5)

      first = ExUnit.CaptureLog.capture_log(fn -> Tax.check_incident() end)
      again = ExUnit.CaptureLog.capture_log(fn -> Tax.check_incident() end)

      assert first =~ "card hold has 2 day(s) left"
      refute again =~ "card hold has"
      assert Tax.hold_days_left(Repo.get!(Order, order.id)) == 2
    end

    # Picked and charged with Stripe's final calculation; recording answers `record`.
    defp charged!(ctx, record) do
      order = pick_all(ctx.order, ctx.worker)
      expect(Udo.PaymentsMock, :calculate_tax, fn _, _ -> {:ok, calc(%{id: "taxcalc_final", tax_cents: 75, shipping_tax_cents: 0})} end)
      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1316, _ -> captured_ok() end)
      expect(Udo.PaymentsMock, :record_tax, fn "taxcalc_final", _number, _key -> record end)
      ExUnit.CaptureLog.capture_log(fn -> {:ok, _} = Picking.complete(order.id, ctx.worker) end)
      Repo.get!(Order, order.id)
    end

    defp refund(id, cents, meta \\ %{}), do: %{id: id, amount: cents, status: "succeeded", created: 1, metadata: meta}

    test "charged → recorded with Stripe (reference: the order number); an error is retried on the tax tick", ctx do
      order = charged!(ctx, {:error, {:network, :timeout}})
      assert order.tax_details["todo"] == "record"
      refute order.tax_details["transaction_id"]

      number = order.order_number
      key = "taxtx:#{order.id}"
      expect(Udo.PaymentsMock, :record_tax, fn "taxcalc_final", ^number, ^key -> {:ok, %{id: "tax_1"}} end)
      tick()

      d = Repo.get!(Order, order.id).tax_details
      assert d["transaction_id"] == "tax_1"
      assert d["transaction_total_cents"] == 1316
      refute d["todo"]
    end

    test "a refund before the tax was recorded is reversed once it is", ctx do
      order = charged!(ctx, {:error, {:network, :timeout}})
      :ok = Tax.refunded(order)
      assert Repo.get!(Order, order.id).tax_details["reversal_due"] == true

      expect(Udo.PaymentsMock, :record_tax, fn _, _, _ -> {:ok, %{id: "tax_1"}} end)
      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_1", 500)]} end)
      ref = "#{order.order_number}-refund-re_1"
      expect(Udo.PaymentsMock, :reverse_tax, fn "tax_1", ^ref, 500, ^ref -> {:ok, %{id: "tax_rev_1"}} end)
      tick()

      d = Repo.get!(Order, order.id).tax_details
      assert d["reversed_cents"] == 500
      assert d["reversed_refunds"] == ["re_1"]
      refute d["todo"]
      refute d["reversal_due"]
    end

    # A charged, recorded order: 13.16 recorded, `captured` charged, `tip` of it the tip.
    defp recorded!(ctx, captured, tip, total \\ 1316) do
      details =
        Udo.DataCase.stripe_tax_details(%{"final_calculation_id" => "taxcalc_final", "transaction_id" => "tax_1",
                                          "transaction_total_cents" => total, "capture_cents" => captured})

      Repo.update_all(from(o in Order, where: o.id == ^ctx.order.id),
        set: [tax_details: details, payment_status: "captured", tip: Decimal.new(tip)])

      Repo.get!(Order, ctx.order.id)
    end

    test "refunds count against items, fees and tax first, the tip last; each reversal capped at what's left", ctx do
      order = recorded!(ctx, 1516, "2.00")
      test_pid = self()
      stub(Udo.PaymentsMock, :reverse_tax, fn "tax_1", _ref, cents, _key -> send(test_pid, {:reversed, cents}); {:ok, %{id: "r"}} end)

      # 10.00 back: all of it was items, fees and tax.
      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_1", 1000)]} end)
      Tax.reverse(order.id)
      assert_received {:reversed, 1000}

      # 5.16 more completes the charge: the rest of the transaction (3.16), never the tip's 2.00.
      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_1", 1000), refund("re_2", 516)]} end)
      Tax.reverse(order.id)
      assert_received {:reversed, 316}

      # The same refunds again (a repeated webhook): nothing new.
      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_1", 1000), refund("re_2", 516)]} end)
      Tax.reverse(order.id)
      refute_received {:reversed, _}

      assert Repo.get!(Order, order.id).tax_details["reversed_cents"] == 1316
    end

    test "a tip-only refund reverses nothing; a later full refund reverses all that's left, as a partial", ctx do
      order = recorded!(ctx, 1516, "2.00")
      test_pid = self()
      stub(Udo.PaymentsMock, :reverse_tax, fn "tax_1", _ref, cents, _key -> send(test_pid, {:reversed, cents}); {:ok, %{id: "r"}} end)

      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_tip", 200, %{"udo_tip_only" => "true"})]} end)
      Tax.reverse(order.id)
      refute_received {:reversed, _}

      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" ->
        {:ok, [refund("re_tip", 200, %{"udo_tip_only" => "true"}), refund("re_2", 500), refund("re_3", 816)]}
      end)

      Tax.reverse(order.id)
      assert_received {:reversed, 500}
      # The last refund completes the charge: the remaining 8.16 of the transaction.
      assert_received {:reversed, 816}
    end

    test "an order charged less than its transaction (tax went over the hold), fully refunded: all of it is reversed", ctx do
      order = recorded!(ctx, 1316, "0.00", 1341)
      expect(Udo.PaymentsMock, :list_refunds, fn "pi_1" -> {:ok, [refund("re_1", 1316)]} end)
      expect(Udo.PaymentsMock, :reverse_tax, fn "tax_1", _ref, 1341, _key -> {:ok, %{id: "r"}} end)
      Tax.reverse(order.id)
    end

    test "mock orders never record or reverse with Stripe", ctx do
      Repo.update_all(from(o in Order, where: o.id == ^ctx.order.id),
        set: [payment_status: "captured", tax_details: %{"source" => "mock", "tax_cents" => 0, "final_calculation_id" => "taxcalc_x",
                                                          "transaction_id" => "tax_x"}])

      expect(Udo.PaymentsMock, :record_tax, 0, fn _, _, _ -> flunk("mock") end)
      expect(Udo.PaymentsMock, :list_refunds, 0, fn _ -> flunk("mock") end)
      expect(Udo.PaymentsMock, :reverse_tax, 0, fn _, _, _, _ -> flunk("mock") end)

      order = Repo.get!(Order, ctx.order.id)
      assert Tax.record(order.id) == :ok
      assert Tax.refunded(order) == :ok
      assert Tax.reverse(order.id) == :ok
    end

    test "the tax address form: prefilled, checked, one Stripe call, then charged; the log line has no address", ctx do
      order = waiting!(ctx, {:error, :bad_address})

      assert Tax.prefill_address(order) == %{"line1" => "1600 Pennsylvania Ave NW", "city" => "Washington", "state" => "DC", "postal_code" => "20500"}

      assert {:error, %{"state" => _, "postal_code" => _}} =
               Tax.check_address(order.id, %{"line1" => "1 Main St", "city" => "Washington", "state" => "ZZ", "postal_code" => "123"}, ctx.admin)

      params = %{"line1" => "600 Pennsylvania Ave SE", "city" => "Washington", "state" => "dc", "postal_code" => "20003"}

      expect(Udo.PaymentsMock, :calculate_tax, 1, fn request, _ ->
        assert %{state: "DC", postal_code: "20003"} = request.address
        {:ok, calc(%{id: "taxcalc_admin", tax_cents: 70, shipping_tax_cents: 0})}
      end)

      assert {:ok, check} = Tax.check_address(order.id, params, ctx.admin)
      assert check.tax.tax_cents == 70
      # 9.41 + fees 3.00 + Stripe's 0.70
      assert Decimal.equal?(check.total, "13.11")

      expect(Udo.PaymentsMock, :capture_intent, fn "pi_1", 1311, _ -> captured_ok() end)
      log = ExUnit.CaptureLog.capture_log(fn -> assert {:ok, _} = Tax.use_address(order.id, check, ctx.admin) end)

      assert log =~ "tax address changed by admin #{ctx.admin.id}"
      refute log =~ "Pennsylvania"

      done = Repo.get!(Order, order.id)
      refute Picking.tax_pending?(done)
      assert done.payment_status == "captured"
      assert done.tax_details["address"]["postal_code"] == "20003"

      assert %{"type" => "tax_address", "old" => %{"postal_code" => "20500"}, "new" => %{"postal_code" => "20003"}, "by" => by} =
               List.last(done.final_adjustments)

      assert by == to_string(ctx.admin.id)
    end

    test "\"Check tax\" is billed: 3 an hour per order, then refused without a call", ctx do
      order = waiting!(ctx, {:error, :bad_address})
      for _ <- 1..3, do: assert(Tax.allow_call({:admin_check, order.id}) == :ok)

      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("over the limit") end)
      params = %{"line1" => "600 Pennsylvania Ave SE", "city" => "Washington", "state" => "DC", "postal_code" => "20003"}
      assert Tax.check_address(order.id, params, ctx.admin) == {:error, :too_many_tax_checks}
    end
  end

  describe "mock orders" do
    test "a stubbed $0 calculation marked mock: no Stripe call when it's created or picked" do
      tester = tester!()
      mock_store!("grocery")
      expect(Udo.PaymentsMock, :calculate_tax, 0, fn _, _ -> flunk("mock orders never call Stripe") end)

      Udo.ZoneFixtures.stub_google()
      assert {:ok, order} = Udo.Orders.create_mock_order(tester, "grocery")
      assert order.tax_details == %{"source" => "mock", "tax_cents" => 0}
      assert Decimal.equal?(order.tax, "0")

      assert {:ok, picked} = Picking.admin_set_status(order.id, "picked", admin!(), notify: false)
      assert picked.status == "picked"
      refute Picking.tax_pending?(picked)
      assert Decimal.equal?(picked.tax, "0")
    end
  end

  describe "picking estimate" do
    test "each line at its own Stripe rate, found by its place at checkout, even after a line is removed" do
      order = %Order{
        tax: Decimal.new("0.56"),
        tax_details: %{"source" => "stripe", "tax_cents" => 95, "subtotal_cents" => 698,
                       "line_taxes" => [%{"ref" => "item-0", "amount_cents" => 349, "tax_cents" => 35},
                                        %{"ref" => "item-1", "amount_cents" => 349, "tax_cents" => 21},
                                        %{"ref" => "service_fee", "amount_cents" => 150, "tax_cents" => 9},
                                        %{"ref" => "delivery_fee", "tax_cents" => 30}]}
      }

      line = fn ref, qty -> %{"tax_ref" => ref, "unit_price" => "3.49", "qty" => qty, "pick_status" => "pending"} end

      # Both lines: 35 + 21 + fees 9 + 30
      assert Decimal.equal?(Totals.estimate_tax(order, [line.("item-0", 1), line.("item-1", 1)]), "0.95")
      # item-0 removed: item-1 keeps its own (lower) rate, not item-0's.
      assert Decimal.equal?(Totals.estimate_tax(order, [line.("item-1", 1)]), "0.60")
      # A line Stripe never priced uses the items' overall rate (56 / 698).
      assert Decimal.equal?(Totals.estimate_tax(order, [line.("item-9", 1)]), "0.67")
    end

    test "line taxes that don't add up to Stripe's total: the overall rate, and a warning" do
      order = %Order{
        order_number: "UDO-GUARD",
        tax_details: %{"source" => "stripe", "tax_cents" => 64, "subtotal_cents" => 698,
                       "line_taxes" => [%{"ref" => "item-0", "amount_cents" => 698, "tax_cents" => 42},
                                        %{"ref" => "service_fee", "amount_cents" => 150, "tax_cents" => 9},
                                        %{"ref" => "delivery_fee", "tax_cents" => 30}]}
      }

      line = %{"tax_ref" => "item-0", "unit_price" => "3.49", "qty" => 2, "pick_status" => "pending"}

      log = ExUnit.CaptureLog.capture_log(fn -> assert Decimal.equal?(Totals.estimate_tax(order, [line]), "0.64") end)
      assert log =~ "UDO-GUARD"
      assert log =~ "don't add up"
    end

    test "no line taxes: Stripe's tax ÷ the subtotal it was worked out on" do
      order = %Order{tax_details: %{"source" => "stripe", "tax_cents" => 60, "subtotal_cents" => 1000, "line_taxes" => []}}
      assert Decimal.equal?(Totals.estimate_tax(order, [%{"unit_price" => "5.00", "qty" => 1}]), "0.30")
    end

    test "after \"picked\", Stripe's final tax; an unknown source is an error, not a default" do
      final = %Order{tax_details: %{"source" => "stripe", "final_tax_cents" => 99, "line_taxes" => []}}
      assert Decimal.equal?(Totals.estimate_tax(final, []), "0.99")

      assert_raise ArgumentError, ~r/no known source/, fn ->
        Totals.estimate_tax(%Order{id: "o1", tax_details: %{"source" => "fixed"}}, [])
      end
    end
  end
end
