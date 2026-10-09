defmodule UdoWeb.ItemCardTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest

  @brand_id "brand-1"
  @item %{name: "Bananas", description: "1 lb", price: 0.69, image_url: "", product_id: nil}

  defp key, do: Udo.Carts.product_key(%{brand_id: @brand_id, name: @item.name, description: @item.description})

  defp card(qty, dom_id \\ "a0-0") do
    render_component(&UdoWeb.ItemCard.item_card/1,
      item: @item,
      brand_id: @brand_id,
      quantities: if(qty > 0, do: %{key() => qty}, else: %{}),
      dom_id: dom_id
    )
  end

  test "not in the cart: shows the Add pill and no stepper hook" do
    html = card(0)

    assert html =~ ~s(phx-click="add_item")
    assert html =~ "Add Bananas to cart"
    refute html =~ "QtyStepper"
  end

  test "in the cart: collapsed badge wired to the QtyStepper hook" do
    html = card(3)

    assert html =~ ~s(id="qty-a0-0-#{key()}")
    assert html =~ ~s(phx-hook="QtyStepper")
    assert html =~ ~s(aria-expanded="false")
    assert html =~ "3 ct"
    refute html =~ ~s(phx-click="add_item")
  end

  test "stepper buttons set the quantity one down and one up" do
    html = card(3)

    assert html =~ ~r/data-minus[^>]*phx-value-qty="2"/
    assert html =~ ~r/data-plus[^>]*phx-value-qty="4"/
  end

  test "the same product in two places gets distinct hook ids" do
    refute card(1, "a0-0") =~ ~s(id="qty-a1-2-)
    assert card(1, "a1-2") =~ ~s(id="qty-a1-2-#{key()}")
  end

  test "width: fixed for aisle rows by default, overridable for grids" do
    assert card(0) =~ "w-40 sm:w-48 flex-shrink-0"

    html =
      render_component(&UdoWeb.ItemCard.item_card/1,
        item: @item, brand_id: @brand_id, quantities: %{}, dom_id: "g0", class: "w-full")

    assert html =~ "w-full"
    refute html =~ "w-40"
  end
end
