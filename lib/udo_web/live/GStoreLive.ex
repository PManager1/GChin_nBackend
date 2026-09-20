defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  import UdoWeb.CategoryRibbon

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  # @impl true
  # def mount(%{"id" => id}, _session, socket) do
  #   brand_result = Udo.BrandSearchAPI.get_brand(id)
  #   IO.inspect(brand_result, label: ">>> BRAND SEARCH RESULT")

  #   aisles_result = Udo.BrandSearchAPI.get_aisles(id)
  #   IO.inspect(aisles_result, label: ">>> AISLES RESULT")

  #   brand = case brand_result do
  #     {:ok, data} -> data
  #     {:error, _} -> nil
  #   end

  #   aisles = case aisles_result do
  #     {:ok, data} -> data
  #     {:error, _} -> []
  #   end

  #    quantities =
  #     case socket.assigns[:current_user] do
  #       %{id: uid} ->
  #         case Udo.Carts.get_cart(uid, id) do
  #           nil -> %{}
  #           cart -> Map.new(cart.items, &{&1.product_key, &1.quantity})
  #         end
  #      _ -> %{}
  #   end

  #   {:ok, assign(socket, brand: brand, brand_id: id, aisles: aisles, quantities: quantities, cart_count: 0, selected_item: nil ), layout: {UdoWeb.Layouts, :app}}
  # end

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


         <div :for={item <- aisle.items}
           phx-click="open_item"
           phx-value-name={item.name}
            phx-value-description={item.description}
            phx-value-price={item.price}
            phx-value-image_url={item.image_url}
           class="flex-shrink-0 w-48 bg-white rounded-2xl border border-gray-200 relative shadow-sm hover:shadow-md transition cursor-pointer">
            <%!-- Add button floating directly on top right of card container --%>

            <% key = Udo.Carts.product_key(%{brand_id: @brand_id, name: item.name, description: item.description}) %>
            <% qty = Map.get(@quantities, key, 0) %>

           <%!-- Add button --%>
            <button :if={qty == 0} type="button"
              phx-click="add_item"
              phx-value-name={item.name}
              phx-value-description={item.description}
              phx-value-price={item.price}
              phx-value-image_url={item.image_url}
              class="absolute top-2 right-2 z-20 bg-orange-500 hover:bg-orange-600 text-white font-semibold text-sm px-4 py-1.5 rounded-full shadow-md cursor-pointer select-none flex items-center gap-1.5 transition-transform active:scale-95">
              <span class="text-base font-bold leading-none">+</span>
              <span>Add</span>
            </button>

            <%!-- Quantity Stepper --%>
            <div :if={qty > 0} class="absolute top-2.5 right-2.5 z-20 flex items-center gap-2 bg-orange-500 text-white font-bold text-sm px-3 py-1.5 rounded-full shadow-md select-none">
              <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty - 1} class="hover:opacity-80 cursor-pointer text-base leading-none">−</button>
              <span class="text-xs font-extrabold">{qty} ct</span>
              <button type="button" phx-click="set_quantity" phx-value-key={key} phx-value-qty={qty + 1} class="hover:opacity-80 cursor-pointer text-base leading-none">+</button>
            </div>


            <div class="w-full h-40 bg-white flex items-center justify-center overflow-hidden rounded-t-2xl p-2">
              <img :if={item.image_url != ""} src={item.image_url} alt={item.name} class="w-full h-full object-contain" />
            </div>

            <div class="p-3">
              <p :if={item.price} class="font-bold text-gray-900">${:erlang.float_to_binary(item.price * 1.0, decimals: 2)}</p>
              <p class="text-sm text-gray-800 truncate">{item.name}</p>
              <p class="text-xs text-gray-500">{item.description}</p>
            </div>

          </div>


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
  def handle_info(:close_item_modal, socket) do
    {:noreply, assign(socket, selected_item: nil)}
  end

  @impl true
  def handle_info({:open_item_modal, item}, socket) do
    {:noreply, assign(socket, selected_item: item)}
  end



@impl true
def handle_info({:item_added_to_cart, item, qty}, socket) do
  case socket.assigns[:current_user] do
    nil ->
      send_update(UdoWeb.HeaderComponent, id: "global-header", show_signin_modal: true)
      {:noreply, assign(socket, selected_item: nil)}

    user ->
      attrs = %{
        brand_id: socket.assigns.brand_id,
        brand_name: socket.assigns.brand["name"],
        brand_logo_url: socket.assigns.brand["logoUrl"],
        name: item.name,
        description: item.description,
        price: item.price,
        image_url: item.image_url
      }

      {:ok, cart_item} = Udo.Carts.add_item(user.id, socket.assigns.brand_id, attrs)
      key = cart_item.product_key

      if qty > 1 do
        Udo.Carts.set_quantity(user.id, socket.assigns.brand_id, key, qty)
      end

      send_update(UdoWeb.CartComponent,
        id: "cart-sidebar",
        active_brand_id: socket.assigns.brand_id,
        current_user_id: user.id,
        open: true
      )

      quantities = Map.put(socket.assigns.quantities, key, qty)

      {:noreply, assign(socket, selected_item: nil, quantities: quantities)}
  end
end


@impl true
def handle_info({:cart_updated, _brand_id}, socket) do
  quantities =
    case socket.assigns[:current_user] do
      %{id: uid} ->
        case Udo.Carts.get_cart(uid, socket.assigns.brand_id) do
          nil -> %{}
          cart -> Map.new(cart.items, &{&1.product_key, &1.quantity})
        end

      _ ->
        %{}
    end

  {:noreply, assign(socket, quantities: quantities)}
end


@impl true
  def handle_info({:address_selected, address}, socket) do
    # Extract display string from address map or use directly
    address_text =
      case address do
        %{display: display} -> display
        %{"display" => display} -> display
        str when is_binary(str) -> str
        _ -> "Please input your address."
      end

    {:noreply, assign(socket, current_address: address_text)}
  end



  @impl true
  def handle_info(_other, socket), do: {:noreply, socket}






 def handle_event("add_item", params, socket) do
  case socket.assigns.current_user do
    nil ->
      send_update(UdoWeb.HeaderComponent, id: "global-header", show_signin_modal: true)
      {:noreply, socket}

    user ->
      attrs = %{
        brand_id: socket.assigns.brand_id,
        brand_name: socket.assigns.brand["name"],
        brand_logo_url: socket.assigns.brand["logoUrl"],
        name: params["name"], description: params["description"],
        price: params["price"], image_url: params["image_url"]
      }
      {:ok, item} = Udo.Carts.add_item(user.id, socket.assigns.brand_id, attrs)
      send_update(UdoWeb.CartComponent,
            id: "cart-sidebar",
            active_brand_id: socket.assigns.brand_id,
            current_user_id: socket.assigns.current_user.id,
            open: true
          )
      {:noreply, assign(socket, :quantities, Map.put(socket.assigns.quantities, item.product_key, item.quantity))}
  end
end



def handle_event("set_quantity", %{"key" => key, "qty" => qty}, socket) do
  qty = String.to_integer(qty)
  Udo.Carts.set_quantity(socket.assigns.current_user.id, socket.assigns.brand_id, key, qty)
  send_update(UdoWeb.CartComponent,
        id: "cart-sidebar",
        active_brand_id: socket.assigns.brand_id,
        current_user_id: socket.assigns.current_user.id
      )
  {:noreply, assign(socket, :quantities, Map.put(socket.assigns.quantities, key, qty))}
end

def handle_event("open_item", params, socket) do
  item = %{name: params["name"], description: params["description"], price: params["price"], image_url: params["image_url"]}
  {:noreply, assign(socket, :selected_item, item)}
end




def handle_info({:item_modal_closed}, socket), do: {:noreply, assign(socket, :selected_item, nil)}


end
