defmodule UdoWeb.OrderReorderLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.CatalogFixtures
  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures, only: [order!: 2]

  alias Udo.Carts
  alias Udo.Picking.Items

  setup %{conn: conn} do
    user = user!()
    store = store!()
    milk = product!(store, "Milk", "3.49", description: "1 gal")
    line = Items.new_line(%{"product_id" => milk.product.id, "name" => "Milk", "price" => "3.49", "qty" => 2})
    done = order!(user, %{brand_id: store.id, brand_name: store.name, status: "completed", items_snapshot: [line]})
    open = order!(user, %{brand_id: store.id, brand_name: store.name, status: "confirmed", items_snapshot: [line]})
    token = Udo.Accounts.generate_user_session_token(user)

    {:ok, conn: init_test_session(conn, %{"user_token" => token}), user: user, store: store, done: done, open: open,
     milk_id: milk.product.id}
  end

  defp milk(user, store), do: Carts.get_cart(user.id, store.id).items |> Enum.map(&{&1.name, &1.quantity})

  test "Order again shows only on finished orders", %{conn: conn, done: done, open: open} do
    {:ok, view, _html} = live(conn, ~p"/orders")

    assert has_element?(view, ~s(button[phx-click="reorder"][phx-value-order-id="#{done.id}"]))
    refute has_element?(view, ~s(button[phx-click="reorder"][phx-value-order-id="#{open.id}"]))
  end

  test "fills the cart and goes to checkout for that store", %{conn: conn, user: user, store: store, done: done} do
    {:ok, view, _html} = live(conn, ~p"/orders")

    render_click(view, "reorder", %{"order-id" => done.id})
    flash = assert_redirect(view, "/checkout?brand_id=#{store.id}")
    assert flash["info"] =~ "Added to your cart."
    assert milk(user, store) == [{"Milk", 2}]
  end

  test "asks before touching a cart with items; Add to cart adds once", %{conn: conn, user: user, store: store, done: done} = ctx do
    # Added from the store page, which keys the line by the product id.
    {:ok, _} = Carts.add_item(user.id, store.id, %{product_id: ctx.milk_id, brand_id: store.id, name: "Milk", description: "1 gal", price: "3.49"})
    {:ok, view, _html} = live(conn, ~p"/orders")

    html = render_click(view, "reorder", %{"order-id" => done.id})
    assert html =~ "Your cart already has items"
    assert html =~ "Replace cart"
    assert milk(user, store) == [{"Milk", 1}]

    assert {:error, {:live_redirect, _}} = render_click(view, "reorder_confirm", %{"mode" => "merge"})
    assert milk(user, store) == [{"Milk", 3}]
  end

  test "Cancel closes the prompt and changes nothing", %{conn: conn, user: user, store: store, done: done} do
    {:ok, _} = Carts.add_item(user.id, store.id, %{brand_id: store.id, name: "Milk", description: "1 gal", price: "3.49"})
    {:ok, view, _html} = live(conn, ~p"/orders")

    render_click(view, "reorder", %{"order-id" => done.id})
    refute render_click(view, "reorder_cancel", %{}) =~ "Your cart already has items"
    # A stray confirm with no prompt open does nothing.
    render_click(view, "reorder_confirm", %{"mode" => "replace"})
    assert milk(user, store) == [{"Milk", 1}]
  end

  test "Load more brings the next page", %{conn: conn, user: user, store: store} do
    line = Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 1})
    for _ <- 1..20, do: order!(user, %{brand_id: store.id, status: "completed", items_snapshot: [line]})
    {:ok, view, _html} = live(conn, ~p"/orders")

    # 22 orders, 20 a page.
    assert view |> render() |> count_cards() == 20
    html = render_click(view, "load_more", %{})
    assert count_cards(html) == 22
    refute html =~ "Load more orders"
  end

  defp count_cards(html), do: html |> String.split(~s(phx-click="open_chat")) |> length() |> Kernel.-(1)

  test "another customer's order id touches no cart", %{conn: conn, store: store} do
    other = user!()
    line = Items.new_line(%{"name" => "Milk", "price" => "3.49", "qty" => 1})
    theirs = order!(other, %{brand_id: store.id, status: "completed", items_snapshot: [line]})
    {:ok, view, _html} = live(conn, ~p"/orders")

    assert render_click(view, "reorder", %{"order-id" => theirs.id}) =~ "We couldn&#39;t find that order."
    assert Carts.get_cart(other.id, store.id) == nil
  end
end
