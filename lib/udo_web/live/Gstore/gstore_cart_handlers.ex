defmodule UdoWeb.GStoreCartHandlers do
  @moduledoc """
  Shared cart / item-modal handlers for any LiveView rendering the
  grocery item grid (GStoreLive, GStore.CategoryLive). Host module
  must assign :brand_id, :brand, :quantities, :selected_item and
  have :current_user available via on_mount UserAuth.
  """
  defmacro __using__(_opts) do
    quote do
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
              image_url: item.image_url,
              product_id: Map.get(item, :product_id)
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
              # open: true
            )

            send(self(), {:cart_updated, socket.assigns.brand_id})   # 👈 add this

            quantities = Map.put(socket.assigns.quantities, key, qty)
            {:noreply, assign(socket, selected_item: nil, quantities: quantities)}
        end
      end

      # GItemModal opened from the cart sidebar: set the quantity rather than add
      @impl true
      def handle_info({:item_qty_updated, key, qty}, socket) do
        case socket.assigns[:current_user] do
          nil ->
            {:noreply, assign(socket, selected_item: nil)}

          user ->
            Udo.Carts.set_quantity(user.id, socket.assigns.brand_id, key, qty)
            notify_cart_changed(socket, user.id)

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
            _ -> %{}
          end

        {:noreply, assign(socket, quantities: quantities)}
      end

      @impl true
      def handle_info({:item_modal_closed}, socket), do: {:noreply, assign(socket, :selected_item, nil)}

      @impl true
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
              name: params["name"],
              description: params["description"],
              price: params["price"],
              image_url: params["image_url"],
              product_id: params["product_id"]
            }

            {:ok, item} = Udo.Carts.add_item(user.id, socket.assigns.brand_id, attrs)
            send(self(), {:cart_updated, socket.assigns.brand_id})

            send_update(UdoWeb.CartComponent,
              id: "cart-sidebar",
              active_brand_id: socket.assigns.brand_id,
              current_user_id: socket.assigns.current_user.id,
              # open: true
            )

            {:noreply, assign(socket, :quantities, Map.put(socket.assigns.quantities, item.product_key, item.quantity))}
        end
      end


      @impl true
      def handle_event("set_quantity", %{"key" => key, "qty" => qty}, socket) do
        qty = String.to_integer(qty)
        Udo.Carts.set_quantity(socket.assigns.current_user.id, socket.assigns.brand_id, key, qty)

        send_update(UdoWeb.CartComponent,
          id: "cart-sidebar",
          active_brand_id: socket.assigns.brand_id,
          current_user_id: socket.assigns.current_user.id
        )

        send(self(), {:cart_updated, socket.assigns.brand_id})   # 👈 the missing line

        {:noreply, assign(socket, :quantities, Map.put(socket.assigns.quantities, key, qty))}
      end

      @impl true
      def handle_event("open_item", params, socket) do
        item = %{name: params["name"], description: params["description"], price: params["price"], image_url: params["image_url"], product_id: params["product_id"]}
        {:noreply, assign(socket, :selected_item, item)}
      end


      defp notify_cart_changed(socket, user_id) do
        brand_id = socket.assigns.brand_id
        send_update(UdoWeb.HeaderComponent, id: "global-header", refresh: true, active_brand_id: brand_id)
        send_update(UdoWeb.CartComponent, id: "cart-sidebar", active_brand_id: brand_id, current_user_id: user_id)
      end

    end
  end
end
