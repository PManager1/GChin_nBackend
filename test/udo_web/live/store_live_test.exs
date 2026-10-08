defmodule UdoWeb.StoreLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.CatalogFixtures

  alias Udo.Carts

  setup %{conn: conn} do
    user = Udo.ChatFixtures.user!()
    store = store!()
    milk = product!(store, "Milk", "3.49", description: "1 gal")
    stub_brand(store, "grocery")

    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, conn: init_test_session(conn, %{"user_token" => token}), user: user, store: store, milk: milk}
  end

  # The store pages read the brand's name, logo and type from the brand API.
  defp stub_brand(brand, type) do
    Req.Test.stub(Udo.BrandSearchAPI, fn conn ->
      Req.Test.json(conn, %{"id" => brand.id, "name" => brand.name, "brandType" => type})
    end)
  end

  defp lines(user, store) do
    case Carts.get_cart(user.id, store.id) do
      nil -> []
      cart -> Enum.map(cart.items, &{&1.name, &1.quantity, &1.product_id, Decimal.to_string(&1.price)})
    end
  end

  defp add_button(product_id), do: ~s(button[phx-click="add_item"][phx-value-product_id="#{product_id}"])

  test "the same product added on /gstore and on /store is one line", %{conn: conn, user: user, store: store, milk: milk} do
    {:ok, gstore, _html} = live(conn, ~p"/gstore/#{store.id}")
    gstore |> element(add_button(milk.product.id)) |> render_click()

    {:ok, page, _html} = live(conn, ~p"/store/#{store.id}")
    # /store renders the catalog id on its cards, like /gstore (the card now shows
    # the stepper, so add the way its Add pill and the item modal do).
    assert has_element?(page, ~s([phx-click="open_item"][phx-value-product_id="#{milk.product.id}"]))
    render_click(page, "add_item", %{"product_id" => milk.product.id})

    assert lines(user, store) == [{"Milk", 2, milk.product.id, "3.49"}]
  end

  test "name and price come from the catalog, not the page", %{conn: conn, user: user, store: store, milk: milk} do
    {:ok, page, _html} = live(conn, ~p"/store/#{store.id}")

    render_click(page, "add_item", %{"product_id" => milk.product.id, "name" => "Free milk", "price" => "0.01"})

    assert lines(user, store) == [{"Milk", 1, milk.product.id, "3.49"}]
  end

  test "an item the store no longer sells is not added", %{conn: conn, user: user, store: store, milk: milk} do
    {:ok, page, _html} = live(conn, ~p"/store/#{store.id}")
    Udo.Repo.update!(Ecto.Changeset.change(milk.shelf, is_available: false))

    assert render_click(page, "add_item", %{"product_id" => milk.product.id}) =~ "This item is no longer available."
    assert render_click(page, "add_item", %{"product_id" => "not-a-product"}) =~ "This item is no longer available."
    assert render_click(page, "add_item", %{"name" => "Milk", "price" => "3.49"}) =~ "This item is no longer available."
    assert lines(user, store) == []

    {:ok, gstore, _html} = live(conn, ~p"/gstore/#{store.id}")
    assert render_click(gstore, "add_item", %{"product_id" => milk.product.id}) =~ "This item is no longer available."
    assert lines(user, store) == []
  end

  test "a menu name used in two sections at two prices stays two lines", %{conn: conn, user: user} do
    diner = store!(%{name: "Wing Spot", brand_type: "restaurant"})
    stub_brand(diner, "restaurant")
    wings = product!(diner, "Bone-in Wings", "14.99", description: "Buffalo")
    party = product!(diner, "Bone-in Wings", "67.49", description: "Buffalo")

    {:ok, page, _html} = live(conn, ~p"/store/#{diner.id}")
    page |> element(add_button(wings.product.id)) |> render_click()
    page |> element(add_button(party.product.id)) |> render_click()

    assert lines(user, diner) |> Enum.map(&elem(&1, 3)) |> Enum.sort() == ["14.99", "67.49"]
  end

  test "menu items (store page and the admin menu) carry the catalog id", %{store: store, milk: milk} do
    assert [%{items: [%{product_id: id, name: "Milk"}]}] = Udo.Menus.list_menu(store.id)
    assert id == milk.product.id
    assert [%{items: [%{product_id: ^id}]}] = Udo.Menus.list_menu(store.id, all: true)
  end
end
