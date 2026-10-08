defmodule Udo.ReorderTest do
  use Udo.DataCase, async: true

  import Udo.CatalogFixtures
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures, only: [order!: 2]

  alias Udo.{Carts, Repo}
  alias Udo.Orders.Reorder
  alias Udo.Picking.Items

  setup do
    store = store!()
    milk = product!(store, "Milk", "3.49", description: "1 gal")
    bread = product!(store, "Bread", "2.99")
    {:ok, user: user!(), store: store, milk: milk, bread: bread}
  end

  # `extra` goes on after new_line/1, which starts every line as "pending".
  defp line(%{product: p}, price, qty, extra \\ %{}),
    do: Map.merge(Items.new_line(%{"product_id" => p.id, "name" => p.name, "price" => price, "qty" => qty}), extra)

  defp past_order!(user, store, lines, status \\ "completed"),
    do: order!(user, %{brand_id: store.id, brand_name: store.name, status: status, items_snapshot: lines})

  defp names(result), do: Enum.map(result.lines, &{&1.name, &1.quantity})

  describe "build/2" do
    test "rebuilds the order at today's prices and says which changed", %{user: user, store: store, milk: milk, bread: bread} do
      order = past_order!(user, store, [line(milk, "3.49", 2), line(bread, "2.49", 1)])

      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Bread", 1}, {"Milk", 2}]
      assert Enum.find(result.lines, &(&1.name == "Bread")).price == Decimal.new("2.99")
      assert result.repriced == [%{name: "Bread", old_price: "2.49", new_price: "2.99"}]
      assert result.skipped == []
    end

    test "skips what the store no longer sells", %{user: user, store: store, milk: milk} do
      gone = product!(store, "Eggs", "4.00", available: false)
      old = product!(store, "Juice", "5.00", discontinued_at: ~N[2026-01-01 00:00:00])
      deleted = %{product: %{id: "no-such-product", name: "Soda"}}

      order = past_order!(user, store, [line(milk, "3.49", 1), line(gone, "4.00", 1), line(old, "5.00", 1), line(deleted, "1.00", 1)])

      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Milk", 1}]
      assert Enum.sort(Enum.map(result.skipped, & &1.name)) == ["Eggs", "Juice", "Soda"]
      assert Enum.all?(result.skipped, &(&1.reason == "unavailable"))
    end

    test "only finished orders can be ordered again", %{user: user, store: store, milk: milk} do
      for status <- ~w(pending confirmed picking in_transit) do
        order = past_order!(user, store, [line(milk, "3.49", 1)], status)
        assert Reorder.build(user, order.id) == {:error, :not_reorderable}
      end

      cancelled = past_order!(user, store, [line(milk, "3.49", 1)], "cancelled")
      assert {:ok, _} = Reorder.build(user, cancelled.id)
    end

    test "restaurants are left out this round", %{user: user} do
      restaurant = store!(%{name: "Pizza Place", brand_type: "restaurant"})
      slice = product!(restaurant, "Slice", "3.00")
      order = past_order!(user, restaurant, [line(slice, "3.00", 1)])

      assert Reorder.build(user, order.id) == {:error, :not_reorderable}
    end

    test "a store that isn't taking orders is refused", %{user: user, milk: milk} do
      for attrs <- [%{is_active: false}, %{accept_online_orders: false}] do
        closed = store!(attrs)
        order = past_order!(user, closed, [line(milk, "3.49", 1)])
        assert Reorder.build(user, order.id) == {:error, :store_unavailable}
      end

      no_location = store!()
      Repo.update_all(Udo.Brands.BrandLocation |> where(brand_id: ^no_location.id), set: [is_active: false])
      order = past_order!(user, no_location, [line(milk, "3.49", 1)])
      assert Reorder.build(user, order.id) == {:error, :store_unavailable}
    end

    test "someone else's order is not found", %{user: user, store: store, milk: milk} do
      theirs = past_order!(user!(), store, [line(milk, "3.49", 1)])
      assert Reorder.build(user, theirs.id) == {:error, :not_found}
      assert Reorder.build(user, "not-a-uuid") == {:error, :not_found}
    end

    test "falls back to an exact name only when one product has it", %{user: user, store: store} do
      _bananas = product!(store, "Bananas", "0.59")
      product!(store, "Apples", "1.00")
      product!(store, "apples", "1.10")

      # App lines whose ids don't match anything in the catalog (a random UUID).
      order =
        past_order!(user, store, [
          Items.new_line(%{"product_id" => Ecto.UUID.generate(), "name" => "bananas ", "price" => "0.59", "qty" => 3}),
          Items.new_line(%{"product_id" => Ecto.UUID.generate(), "name" => "Apples", "price" => "1.00", "qty" => 1})
        ])

      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Bananas", 3}]
      assert result.matched_by_name == [%{name: "bananas ", matched_name: "Bananas"}]
      assert result.skipped == [%{name: "Apples", reason: "ambiguous"}]
    end

    test "matches the store product id the apps send", %{user: user, store: store, milk: milk} do
      app_line = Items.new_line(%{"item_id" => milk.shelf.id, "product_id" => milk.shelf.id, "name" => "Milk", "price" => "3.49", "qty" => 2})
      order = past_order!(user, store, [app_line])

      assert {:ok, %{lines: [%{product_id: id, store_product_id: shelf_id, quantity: 2}]}} = Reorder.build(user, order.id)
      assert {id, shelf_id} == {milk.product.id, milk.shelf.id}
    end

    test "lines with options are skipped; removed lines are left out", %{user: user, store: store, milk: milk, bread: bread} do
      order =
        past_order!(user, store, [
          line(milk, "3.49", 1, %{"options" => ["Extra cold"]}),
          line(bread, "2.99", 1, %{"pick_status" => "removed"})
        ])

      assert Reorder.build(user, order.id) == {:error, :nothing_available}

      order = past_order!(user, store, [line(milk, "3.49", 1, %{"options" => ["Extra cold"]}), line(bread, "2.99", 1)])
      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Bread", 1}]
      assert result.skipped == [%{name: "Milk", reason: "has_options"}]
    end

    test "a replaced line orders the original again, else the approved replacement", %{user: user, store: store, milk: milk} do
      oat = product!(store, "Oat Milk", "4.29")
      replaced = line(milk, "3.49", 1, %{"pick_status" => "replaced", "substitute" => %{"product_id" => oat.product.id, "name" => "Oat Milk"}})

      order = past_order!(user, store, [replaced])
      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Milk", 1}]
      assert result.substituted == []

      Repo.update!(Ecto.Changeset.change(milk.shelf, is_available: false))
      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Oat Milk", 1}]
      assert result.substituted == [%{name: "Milk", substitute_name: "Oat Milk"}]
    end

    test "two lines for the same product become one", %{user: user, store: store, milk: milk} do
      order = past_order!(user, store, [line(milk, "3.49", 1), line(milk, "3.49", 2)])
      assert {:ok, result} = Reorder.build(user, order.id)
      assert names(result) == [{"Milk", 3}]
    end
  end

  describe "into_cart/3" do
    setup %{user: user, store: store, milk: milk, bread: bread} do
      {:ok, order: past_order!(user, store, [line(milk, "3.49", 2), line(bread, "2.99", 1)])}
    end

    defp cart(user, store), do: Carts.get_cart(user.id, store.id).items |> Enum.map(&{&1.name, &1.quantity}) |> Enum.sort()

    test "fills an empty cart", %{user: user, store: store, order: order} do
      Carts.subscribe(user.id)
      assert {:ok, _} = Reorder.into_cart(user, order.id, :check)
      assert cart(user, store) == [{"Bread", 1}, {"Milk", 2}]
      assert_receive {:cart_updated, _}
    end

    test "asks first when the cart has items, then replaces or adds", %{user: user, store: store, order: order, milk: milk} do
      # Added from the store page (which sends the product id): same key as the reorder makes.
      {:ok, _} = Carts.add_item(user.id, store.id, %{product_id: milk.product.id, brand_id: store.id, name: "Milk", description: "1 gal", price: "3.49"})

      assert Reorder.into_cart(user, order.id, :check) == {:error, {:cart_not_empty, 1}}
      assert cart(user, store) == [{"Milk", 1}]

      assert {:ok, _} = Reorder.into_cart(user, order.id, :merge)
      assert cart(user, store) == [{"Bread", 1}, {"Milk", 3}]

      assert {:ok, _} = Reorder.into_cart(user, order.id, :replace)
      assert cart(user, store) == [{"Bread", 1}, {"Milk", 2}]
    end

    test "a merge sets today's price on the lines it adds to", %{user: user, store: store, order: order, bread: bread} do
      {:ok, _} = Carts.add_item(user.id, store.id, %{product_id: bread.product.id, brand_id: store.id, name: "Bread", description: "", price: "1.00"})
      assert {:ok, _} = Reorder.into_cart(user, order.id, :merge)
      assert Enum.find(Carts.get_cart(user.id, store.id).items, &(&1.name == "Bread")).price == Decimal.new("2.99")
    end

    test "two merges at once both land (no lost update)", %{user: user, store: store, order: order, bread: bread} do
      {:ok, _} = Carts.add_item(user.id, store.id, %{product_id: bread.product.id, brand_id: store.id, name: "Bread", description: "", price: "2.99"})

      [a, b] = for _ <- 1..2, do: Task.async(fn -> Reorder.into_cart(user, order.id, :merge) end)
      assert {:ok, _} = Task.await(a)
      assert {:ok, _} = Task.await(b)

      assert cart(user, store) == [{"Bread", 3}, {"Milk", 4}]
    end

    test "never touches another user's cart", %{store: store, order: order} do
      other = user!()
      {:ok, _} = Carts.add_item(other.id, store.id, %{name: "Milk", description: "1 gal", price: "3.49"})

      assert Reorder.into_cart(other, order.id, :replace) == {:error, :not_found}
      assert cart(other, store) == [{"Milk", 1}]
    end
  end

  describe "summary_text/1" do
    test "plain sentences, no reason codes" do
      result = %{
        skipped: [
          %{name: "Eggs", reason: "unavailable"},
          %{name: "Juice", reason: "unavailable"},
          %{name: "Apples", reason: "ambiguous"},
          %{name: "Latte", reason: "has_options"}
        ],
        repriced: [%{name: "Bread", old_price: "2.49", new_price: "2.99"}],
        substituted: [%{name: "Milk", substitute_name: "Oat Milk"}],
        matched_by_name: [%{name: "Bananas", matched_name: "Bananas"}]
      }

      text = Reorder.summary_text(result)

      assert text == [
               "2 items are no longer available: Eggs, Juice.",
               "Apples couldn't be matched exactly; add it from the store.",
               "1 item had customizations; add it again from the store.",
               "The price changed for 1 item.",
               "We added Oat Milk because Milk is out of stock.",
               "We matched Bananas by name; please check it."
             ]

      refute Enum.join(text) =~ ~r/unavailable\b|ambiguous|has_options|matched_by_name/
    end
  end
end
