defmodule Udo.PickingReplacementTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures

  alias Udo.{Payments, Picking, Repo}
  alias Udo.Orders.Order
  alias Udo.Picking.Sweeper

  @t0 ~U[2026-10-08 12:00:00Z]

  # Store catalog for the fixture's brand ("brand-1"): two butters and one from another store.
  setup do
    for {id, name, price, brand, available} <- [
          {"prod_kerrygold", "Kerrygold Unsalted Butter", "3.49", "brand-1", true},
          {"prod_spread", "Butter Spread", "2.99", "brand-1", true},
          {"prod_gone", "Gone Butter", "1.99", "brand-1", false},
          {"prod_elsewhere", "Elsewhere Butter", "0.99", "brand-2", true}
        ] do
      Repo.query!("INSERT INTO products (id, name, unit_size, unit_of_measure, sold_by_weight) VALUES ($1, $2, 8, 'oz', false)",
        [id, name])

      Repo.query!(
        "INSERT INTO brand_products (id, product_id, brand_id, price, is_available) VALUES ($1, $2, $3, $4, $5)",
        [brand <> "_" <> id, id, brand, Decimal.new(price), available]
      )
    end

    customer = user!()
    worker = provider!()
    {:ok, order} = Picking.claim(order!(customer).id, worker)
    {:ok, customer: customer, worker: worker, order: order}
  end

  defp propose(order, worker, name, product_id, now \\ @t0) do
    line = line(order, name)

    Picking.update_item(order.id, worker, line["line_id"],
      %{"status" => "out_of_stock", "substitute_product_id" => product_id, "base_version" => line["version"]},
      now: now)
  end

  defp review(order, customer, name, action, now) do
    Picking.review(order.id, customer, line(order, name)["line_id"], action, now: now)
  end

  test "catalog search: this store's available products only" do
    names = Udo.Products.search_store("brand-1", "butter") |> Enum.map(& &1["name"])
    assert names == ["Butter Spread", "Kerrygold Unsalted Butter"]

    [kerrygold] = Udo.Products.search_store("brand-1", "kerry")
    assert %{"product_id" => "prod_kerrygold", "unit_price" => "3.49", "size" => "8 oz", "sold_by_weight" => false} = kerrygold
  end

  describe "propose" do
    test "the line waits for the customer with a 2-minute deadline and a server price diff", ctx do
      {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")
      bread = line(order, "Bread")

      assert bread["pick_status"] == "replacement_pending"
      assert bread["substitute"]["name"] == "Kerrygold Unsalted Butter"
      assert bread["substitute_picked"] == true
      assert bread["substitution_deadline"] == "2026-10-08T12:02:00Z"
      # 3.49 − 1.25
      assert bread["price_diff"] == "2.24"
      assert order.next_deadline_at == ~U[2026-10-08 12:02:00Z]
    end

    test "the chat gets a line about it, tied to the item", ctx do
      {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")

      assert [%{kind: "system", sender_role: "system", body: "Maria suggested a replacement for Bread", line_id: line_id}] =
               Udo.Messages.list_messages(order.id)

      assert line_id == line(order, "Bread")["line_id"]

      # The chat line carries both items, for both photos.
      [message] = Udo.Messages.list_messages(order.id)
      assert %{line: %{name: "Bread", substitute: %{name: "Kerrygold Unsalted Butter"}}} =
               UdoWeb.Api.MessageJSON.show(%{message: message}).data
      # Nobody is pushed for it (the order-status push covers replacements).
      assert Udo.Messages.push_target(hd(Udo.Messages.list_messages(order.id)), order) == nil
    end

    test "only this store's available products", ctx do
      assert propose(ctx.order, ctx.worker, "Bread", "prod_elsewhere") == {:error, :invalid_substitute}
      assert propose(ctx.order, ctx.worker, "Bread", "prod_gone") == {:error, :invalid_substitute}
    end

    test "refused while replacements are switched off", ctx do
      Application.put_env(:udo, :replacements_enabled, false)
      on_exit(fn -> Application.delete_env(:udo, :replacements_enabled) end)
      assert propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold") == {:error, :replacements_off}
    end

    test "a replacement the card hold can't cover is refused", ctx do
      paid =
        ctx.order
        |> Ecto.Changeset.change(payment_intent_id: "pi_x", authorized_cents: Payments.cents(ctx.order.total_amount) + 50)
        |> Repo.update!()

      # +2.24 plus tax doesn't fit in a 0.50 buffer, even before the customer approves.
      assert propose(paid, ctx.worker, "Bread", "prod_kerrygold") == {:error, :over_authorization}
    end

    test "withdraw: undo before the customer answers puts the line back", ctx do
      {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")
      bread = line(order, "Bread")

      {:ok, order} =
        Picking.update_item(order.id, ctx.worker, bread["line_id"], %{"status" => "pending", "base_version" => bread["version"]})

      bread = line(order, "Bread")
      assert bread["pick_status"] == "pending"
      refute Map.has_key?(bread, "substitute")
      assert order.next_deadline_at == nil
    end
  end

  describe "review" do
    setup ctx do
      {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")
      {:ok, order: order}
    end

    test "approve within the window: replaced, priced at the substitute, repeat is a no-op", ctx do
      {:ok, order} = review(ctx.order, ctx.customer, "Bread", :approve, DateTime.add(@t0, 60))
      bread = line(order, "Bread")
      assert %{"pick_status" => "replaced", "decided_by" => "customer", "line_total" => "3.49"} = bread
      assert order.next_deadline_at == nil

      assert {:ok, %Order{rev: rev}} = review(order, ctx.customer, "Bread", :approve, DateTime.add(@t0, 61))
      assert rev == order.rev

      # The shopper can't undo the customer's decision.
      assert {:error, {:decided, _}} =
               Picking.update_item(order.id, ctx.worker, bread["line_id"], %{"status" => "pending", "base_version" => bread["version"]})
    end

    test "a tap 14s past the deadline still counts; 16s past, the line is removed", ctx do
      assert {:ok, order} = review(ctx.order, ctx.customer, "Bread", :remove, DateTime.add(@t0, 120 + 14))
      assert %{"pick_status" => "removed", "decided_by" => "customer"} = line(order, "Bread")

      {:ok, order} = propose(order, ctx.worker, "Milk", "prod_spread", @t0)

      assert {:error, {:expired, order}} = review(order, ctx.customer, "Milk", :approve, DateTime.add(@t0, 120 + 16))
      assert %{"pick_status" => "removed", "decided_by" => "timeout"} = line(order, "Milk")
    end

    test "only the order's customer can answer", ctx do
      assert review(ctx.order, user!(), "Bread", :approve, @t0) == {:error, :forbidden}
    end
  end

  test "the sweeper removes unanswered replacements, and only once they're overdue", ctx do
    {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")

    Sweeper.sweep(DateTime.add(@t0, 120 + 10), orphans: false)
    assert line(Repo.get!(Order, order.id), "Bread")["pick_status"] == "replacement_pending"

    Sweeper.sweep(DateTime.add(@t0, 120 + 20), orphans: false)
    order = Repo.get!(Order, order.id)
    assert %{"pick_status" => "removed", "decided_by" => "timeout"} = line(order, "Bread")
    assert order.next_deadline_at == nil
  end

  test "after a release, an approved replacement has to be picked again", ctx do
    {:ok, order} = propose(ctx.order, ctx.worker, "Bread", "prod_kerrygold")
    {:ok, order} = review(order, ctx.customer, "Bread", :approve, DateTime.add(@t0, 30))

    {:ok, order} = Picking.unclaim(order.id, ctx.worker)
    bread = line(order, "Bread")
    assert bread["pick_status"] == "replaced"
    assert bread["substitute_picked"] == false

    next = provider!("Next")
    {:ok, order} = Picking.claim(order.id, next)
    bread = line(order, "Bread")

    {:ok, order} =
      Picking.update_item(order.id, next, bread["line_id"], %{"status" => "found", "base_version" => bread["version"]})

    assert %{"pick_status" => "replaced", "substitute_picked" => true} = line(order, "Bread")
  end
end
