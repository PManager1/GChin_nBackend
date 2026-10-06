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
      phx-value-product_id={Map.get(@item, :product_id)}
      class="flex-shrink-0 w-48 bg-white rounded-2xl border border-gray-200 relative shadow-sm hover:shadow-md transition cursor-pointer">

      <% key = Udo.Carts.product_key(%{brand_id: @brand_id, name: @item.name, description: @item.description}) %>
      <% qty = Map.get(@quantities, key, 0) %>

        <button :if={qty == 0} type="button"
          phx-click="add_item"
          phx-value-name={@item.name}
          phx-value-description={@item.description}
          phx-value-price={@item.price}
          phx-value-image_url={@item.image_url}
          phx-value-product_id={Map.get(@item, :product_id)}
          aria-label={"Add #{@item.name} to cart"}
          class="absolute top-2 right-2 z-10 inline-flex items-center justify-center gap-1.5 rounded-full bg-orange-500 px-[18px] py-2 text-[15px] font-semibold text-white shadow-md transition hover:bg-orange-600 active:scale-95 cursor-pointer select-none">
          <svg class="h-4 w-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 4v16m8-8H4" />
          </svg>
          Add
      </button>

      <div :if={qty > 0} class="absolute top-2 right-2 z-10 flex items-center rounded-full bg-orange-500 text-white shadow-md select-none">
        <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty - 1}
          title="Remove"
          class="flex h-[34px] w-[34px] items-center justify-center rounded-l-full text-lg hover:bg-orange-600 cursor-pointer">−</button>
        <span class="min-w-[52px] text-center text-[17px] font-bold">{qty} ct</span>
        <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty + 1}
          title="Add"
          class="flex h-[34px] w-[34px] items-center justify-center rounded-r-full text-lg hover:bg-orange-600 cursor-pointer">+</button>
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
