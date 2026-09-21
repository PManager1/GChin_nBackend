defmodule UdoWeb.ItemCard do
  use Phoenix.Component

  attr :item, :map, required: true
  attr :brand_id, :string, required: true
  attr :quantities, :map, required: true

  def item_card(assigns) do
    ~H"""
    <div
      phx-click="open_item"
      phx-value-name={@item.name}
      phx-value-description={@item.description}
      phx-value-price={@item.price}
      phx-value-image_url={@item.image_url}
      class="flex-shrink-0 w-48 bg-white rounded-2xl border border-gray-200 relative shadow-sm hover:shadow-md transition cursor-pointer">

      <% key = Udo.Carts.product_key(%{brand_id: @brand_id, name: @item.name, description: @item.description}) %>
      <% qty = Map.get(@quantities, key, 0) %>

      <button :if={qty == 0} type="button"
        phx-click="add_item"
        phx-value-name={@item.name}
        phx-value-description={@item.description}
        phx-value-price={@item.price}
        phx-value-image_url={@item.image_url}
        class="absolute top-2 right-2 z-10 bg-orange-500 hover:bg-orange-600 text-white text-sm font-bold px-4 py-2 rounded-full shadow cursor-pointer select-none">
        + Add
      </button>

      <div :if={qty > 0} class="absolute top-2 right-2 flex items-center gap-2 bg-orange-500 text-white rounded-full px-3 py-1.5">
        <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty - 1} class="font-bold cursor-pointer">−</button>
        <span class="text-sm font-bold">{qty} ct</span>
        <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty + 1} class="font-bold cursor-pointer">+</button>
      </div>

      <div class="w-full h-36 bg-white flex items-center justify-center overflow-hidden rounded-t-2xl">
        <img :if={@item.image_url != ""} src={@item.image_url} alt={@item.name} class="w-full h-full object-contain p-2" />
      </div>

      <div class="p-3">
        <p :if={@item.price} class="font-bold text-gray-900">${:erlang.float_to_binary(@item.price * 1.0, decimals: 2)}</p>
        <p class="text-sm text-gray-800 truncate">{@item.name}</p>
        <p class="text-xs text-gray-500">{@item.description}</p>
      </div>
    </div>
    """
  end
end
