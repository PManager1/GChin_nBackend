defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  use UdoWeb.GStoreCartHandlers
  import UdoWeb.CategoryRibbon
  import UdoWeb.ItemCard
  import UdoWeb.GrocerySearch, only: [store_search: 1]

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    brand =
      case Udo.BrandSearchAPI.get_brand(id) do
        {:ok, data} -> data
        {:error, _} -> nil
      end

    if brand && UdoWeb.StorePath.food_store?(brand["brandType"]) do
      {:ok, push_navigate(socket, to: ~p"/store/#{id}")}
    else
      mount_store(id, brand, socket)
    end
  end

  defp mount_store(id, brand, socket) do
    aisles = Udo.Products.list_store_items_by_aisle(id)

    quantities =
      case socket.assigns[:current_user] do
        %{id: uid} ->
          case Udo.Carts.get_cart(uid, id) do
            nil -> %{}
            cart -> Map.new(cart.items, &{&1.product_key, &1.quantity})
          end

        _ ->
          %{}
      end

    socket =
      socket
      |> assign(
        brand: brand,
        brand_id: id,
        aisles: aisles,
        quantities: quantities,
        cart_count: 0,
        selected_item: nil,
        item_modal_brand_id: id
      )
      |> UdoWeb.GrocerySearch.attach(aisles)

    {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div :if={@brand}>
      <div class="flex flex-col md:flex-row md:items-center md:justify-between gap-4 mb-4">
        <div class="flex items-center gap-4">
          <img
            :if={@brand["logoUrl"]}
            src={@brand["logoUrl"]}
            alt={@brand["name"]}
            class="w-16 h-16 rounded-xl object-cover flex-shrink-0"
          />
          <h1 class="text-2xl sm:text-3xl font-bold text-gray-900 break-words">{@brand["name"]}</h1>
        </div>

        <.store_search
          store_name={@brand["name"]}
          query={@search_query}
          open={@search_open}
          index={@search_index}
          aisles={@aisles}
        />
      </div>

      <.category_ribbon brand_id={@brand_id} />

      <%!-- Search results (replaces aisles while a search is active) --%>
      <div :if={@search_term != ""} class="mt-8">
        <div class="flex items-center justify-between mb-3">
          <h2 class="text-xl font-bold text-gray-900">
            Results for "{@search_term}"
            <span class="ml-1 text-base font-medium text-gray-400">({length(@search_results)})</span>
          </h2>
          <button
            type="button"
            phx-click="search_clear"
            class="cursor-pointer text-sm font-semibold text-orange-600 hover:text-orange-700"
          >
            Clear search
          </button>
        </div>

        <div :if={@search_results == []} class="py-16 text-center text-gray-400">
          Nothing in {@brand["name"]} matches "{@search_term}".
        </div>

        <div class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 gap-x-4 gap-y-10 mt-6">
          <.item_card :for={{item, i} <- Enum.with_index(@search_results)} dom_id={"s#{i}"} item={item} brand_id={@brand_id} quantities={@quantities} class="w-full" />
        </div>
      </div>

      <%!-- Normal aisle view --%>
      <div :if={@search_term == ""}>
        <div :if={@aisles == []} class="py-16 text-center text-gray-400">
          No items found for this store yet.
        </div>

        <div
            :for={{aisle, idx} <- Enum.with_index(@aisles)}
            id={"aisle-#{idx}"}
            phx-hook="AisleScroller"
            class="mt-8"
          >
            <div class="flex items-center justify-between mb-3">
              <h2 class="text-xl font-bold text-gray-900">{aisle.category}</h2>
              <%!-- Starts hidden: AisleScroller shows the arrows only when the row can scroll. --%>
              <div data-controls class="invisible flex gap-2">
                <button
                  type="button"
                  data-prev
                  aria-label={"Scroll #{aisle.category} left"}
                  class="size-10 rounded-full border border-gray-300 bg-white flex items-center justify-center text-gray-700 hover:bg-gray-50 transition disabled:opacity-30 disabled:cursor-default disabled:hover:bg-white"
                >
                  <.icon name="hero-chevron-left" class="size-5" />
                </button>
                <button
                  type="button"
                  data-next
                  aria-label={"Scroll #{aisle.category} right"}
                  class="size-10 rounded-full border border-gray-300 bg-white flex items-center justify-center text-gray-700 hover:bg-gray-50 transition disabled:opacity-30 disabled:cursor-default disabled:hover:bg-white"
                >
                  <.icon name="hero-chevron-right" class="size-5" />
                </button>
              </div>
            </div>

            <div
              data-row
              class="flex gap-4 overflow-x-auto pb-2 [scrollbar-width:none] [-ms-overflow-style:none] [&::-webkit-scrollbar]:hidden"
            >
              <.item_card :for={{item, i} <- Enum.with_index(aisle.items)} dom_id={"a#{idx}-#{i}"} item={item} brand_id={@brand_id} quantities={@quantities} />
            </div>
          </div>



      </div>

      <.live_component
        module={UdoWeb.GItemModal}
        id="item-modal"
        item={@selected_item}
        recommended={@aisles |> Enum.flat_map(& &1.items) |> Enum.take(8)}
      />
    </div>

    <div :if={!@brand}>
      <h1 class="text-3xl font-bold text-gray-900">Store not found</h1>
    </div>
    """
  end

  @impl true
  def handle_info(_other, socket), do: {:noreply, socket}
end
