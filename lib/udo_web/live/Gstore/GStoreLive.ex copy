defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  use UdoWeb.GStoreCartHandlers
  import UdoWeb.CategoryRibbon
  import UdoWeb.ItemCard

  on_mount {UdoWeb.UserAuth, :mount_current_user}


  @impl true
  def mount(%{"id" => id}, _session, socket) do
    brand_result = Udo.BrandSearchAPI.get_brand(id)

    brand = case brand_result do
      {:ok, data} -> data
      {:error, _} -> nil
    end

    aisles = Udo.Products.list_store_items_by_aisle(id)

    quantities =
      case socket.assigns[:current_user] do
        %{id: uid} ->
          case Udo.Carts.get_cart(uid, id) do
            nil -> %{}
            cart -> Map.new(cart.items, &{&1.product_key, &1.quantity})
          end
        _ -> %{}
      end

    {:ok,
    assign(socket, brand: brand, brand_id: id, aisles: aisles, quantities: quantities, cart_count: 0, selected_item: nil),
    layout: {UdoWeb.Layouts, :app}}
  end





  @impl true
  @spec render(any()) :: Phoenix.LiveView.Rendered.t()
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

          <.item_card :for={item <- aisle.items} item={item} brand_id={@brand_id} quantities={@quantities} />

        </div>
      </div>

      <.live_component module={UdoWeb.GItemModal} id="item-modal" item={@selected_item}recommended={@aisles |> Enum.flat_map(& &1.items) |> Enum.take(8)} />


    </div>

    <div :if={!@brand}>
      <h1 class="text-3xl font-bold text-gray-900">Store not found</h1>
    </div>
    """
  end


  @impl true
  def handle_info(_other, socket), do: {:noreply, socket}


end
