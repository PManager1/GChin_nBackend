defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  import UdoWeb.CategoryRibbon

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    brand_result = Udo.BrandSearchAPI.get_brand(id)
    IO.inspect(brand_result, label: ">>> BRAND SEARCH RESULT")

    aisles_result = Udo.BrandSearchAPI.get_aisles(id)
    IO.inspect(aisles_result, label: ">>> AISLES RESULT")

    brand = case brand_result do
      {:ok, data} -> data
      {:error, _} -> nil
    end

    aisles = case aisles_result do
      {:ok, data} -> data
      {:error, _} -> []
    end

    {:ok,
     assign(socket, brand: brand, brand_id: id, aisles: aisles, cart_count: 0),
     layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div :if={@brand}>
      <div class="flex items-center gap-4 mb-4">
        <img :if={@brand["logoUrl"]} src={@brand["logoUrl"]} alt={@brand["name"]} class="w-16 h-16 rounded-xl object-cover flex-shrink-0" />
        <div>
          <h1 class="text-3xl font-bold text-gray-900">{@brand["name"]}</h1>
        </div>
      </div>

      <.category_ribbon brand_id={@brand_id} />

      <div :if={@aisles == []} class="py-16 text-center text-gray-400">
        No items found for this store yet.
      </div>

      <div :for={aisle <- @aisles} class="mt-8">
        <h2 class="text-xl font-bold text-gray-900 mb-3">{aisle.category}</h2>
        <div class="flex gap-4 overflow-x-auto pb-2 [scrollbar-width:none] [-ms-overflow-style:none] [&::-webkit-scrollbar]:hidden">

         <div :for={item <- aisle.items} class="flex-shrink-0 w-48 bg-white rounded-2xl border border-gray-200 overflow-hidden relative shadow-sm hover:shadow-md transition">
            <%!-- Add button floating directly on top right of card container --%>
            <button type="button" disabled
              class="absolute top-2 right-2 z-10 bg-orange-500 text-white text-xs font-bold px-3 py-1.5 rounded-full shadow-md opacity-90 cursor-not-allowed"
              title="Cart not wired up yet">
              + Add
            </button>

            <div class="w-full h-36 bg-gray-50 flex items-center justify-center overflow-hidden">
              <img :if={item.image_url != ""} src={item.image_url} alt={item.name} class="w-full h-full object-contain p-2" />
            </div>



            <div class="p-3">
              <p :if={item.price} class="font-bold text-gray-900">${:erlang.float_to_binary(item.price * 1.0, decimals: 2)}</p>
              <p class="text-sm text-gray-800 truncate">{item.name}</p>
              <p class="text-xs text-gray-500">{item.description}</p>
            </div>
          </div>
        </div>
      </div>
    </div>

    <div :if={!@brand}>
      <h1 class="text-3xl font-bold text-gray-900">Store not found</h1>
    </div>
    """
  end
end
