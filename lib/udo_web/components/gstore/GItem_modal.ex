defmodule UdoWeb.GItemModal do
  use UdoWeb, :live_component

  # @impl true
  # def update(assigns, socket) do
  #   socket = assign(socket, assigns)

  #   socket =
  #     if just_opened?(socket) do
  #       assign(socket, qty: 1, custom_mode: false, custom_value: "", added: false, initialized: true)
  #     else
  #       socket |> assign_new(:qty, fn -> 1 end) |> assign_new(:custom_mode, fn -> false end)
  #       |> assign_new(:custom_value, fn -> "" end) |> assign_new(:added, fn -> false end)
  #       |> assign_new(:initialized, fn -> false end)
  #     end

  #   {:ok, socket}
  # end

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if assigns[:item] == nil do
        assign(socket, initialized: false)
      else
        if just_opened?(socket) do
          # Opened from the cart sidebar → start at the item's current cart quantity
          qty = Map.get(assigns.item, :quantity) || 1
          custom = qty > 15
          assign(socket, qty: qty, custom_mode: custom, custom_value: (custom && to_string(qty)) || "", added: false, initialized: true)
        else
          socket
          |> assign_new(:qty, fn -> 1 end)
          |> assign_new(:custom_mode, fn -> false end)
          |> assign_new(:custom_value, fn -> "" end)
          |> assign_new(:added, fn -> false end)
        end
      end

    {:ok, socket}
  end

  defp just_opened?(socket), do: Map.get(socket.assigns, :item) != nil and Map.get(socket.assigns, :initialized, false) == false

 @impl true
def render(assigns) do
  ~H"""
  <div>
    <div :if={@item} class="fixed inset-0 z-50 flex items-end sm:items-center justify-center p-0 sm:p-4"
     phx-window-keydown="close" phx-key="escape" phx-target={@myself}>

  <%!-- Backdrop: only clicks directly on this close the modal --%>
  <div class="absolute inset-0 bg-black/50" phx-click="close" phx-target={@myself}></div>

  <div class="relative bg-white w-full max-w-4xl max-h-[100dvh] sm:h-auto sm:max-h-[850px] sm:rounded-2xl shadow-2xl flex flex-col overflow-hidden z-10">

        <%!-- Header --%>
        <div class="sticky top-0 z-20 flex items-center justify-between px-4 pt-6 pb-3 min-h-[56px] bg-white/95 backdrop-blur-md border-b border-gray-100">
          <div class="w-5"></div>
          <div class="flex items-center gap-1">
            <button type="button" phx-click="close" phx-target={@myself} aria-label="Close" class="p-1.5 rounded-full hover:bg-gray-100 text-gray-700 transition cursor-pointer">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2.5"><path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12"/></svg>
            </button>
          </div>
        </div>

        <%!-- Scrollable Body --%>
        <div class="flex-1 overflow-y-auto px-4 sm:px-6 py-3 sm:py-4 space-y-6 sm:space-y-10 pb-16 sm:pb-4">

          <%!-- 1. Main Grid (Image on left, details on right) --%>

          <div class="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-8 items-start">
            <div>
              <div class="flex items-center justify-center aspect-square w-full max-h-[45vh] md:max-h-none overflow-hidden">
                <img
                  :if={@item.image_url != ""}
                  src={@item.image_url}
                  alt={@item.name}
                  class="w-full h-full object-contain"
                />
                <div :if={@item.image_url == ""} class="text-6xl text-gray-300">🫐</div>
              </div>
            </div>

            <div class="space-y-4 sm:space-y-6">
              <span class="inline-block px-2.5 py-1 text-xs font-medium text-emerald-800 bg-emerald-50 rounded-md">Usually Available</span>

              <h1 class="text-2xl sm:text-3xl font-bold text-gray-900 tracking-tight">{@item.name}</h1>

              <p class="text-xl font-bold text-gray-900">
                {if @item.price in [nil, ""], do: "Price unavailable", else: "$#{@item.price}"}
              </p>

              <div class="flex items-center gap-2">
                <div class="relative inline-block">
                  <form phx-change="set_qty" phx-target={@myself}>
                    <select name="qty" class="bg-gray-100 border-none rounded-full pl-4 pr-8 py-2 font-medium text-sm text-gray-800 appearance-none cursor-pointer focus:outline-none focus:ring-2 focus:ring-black">
                      <option :for={n <- 1..15} value={n} selected={@qty == n and !@custom_mode}>{n}</option>
                      <option value="custom" selected={@custom_mode}>Custom…</option>
                    </select>
                  </form>
                  <svg class="absolute right-3 top-1/2 -translate-y-1/2 w-3.5 h-3.5 text-gray-500 pointer-events-none" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7"/></svg>
                </div>
                <input :if={@custom_mode} type="number" min="1" value={@custom_value} phx-keyup="set_custom_qty" phx-target={@myself}
                  class="w-24 bg-gray-100 border-none rounded-full px-4 py-2 font-medium text-sm text-gray-800 focus:outline-none focus:ring-2 focus:ring-black" placeholder="Qty" />
              </div>

              <div class="pt-2 space-y-1.5">
                <h4 class="text-sm font-bold text-gray-900">Details</h4>
                <p class="text-xs text-gray-600 leading-relaxed">{@item.description}</p>
              </div>
            </div>
          </div>

          <%!-- 2. Recommended Items Carousel (Below main grid) --%>
          <div :if={assigns[:recommended] && @recommended != []} class="space-y-3 pt-4">
            <h3 class="text-[17px] font-semibold text-gray-900">Often bought with</h3>
            <div class="flex gap-4 overflow-x-auto pb-2 [scrollbar-width:none] [-ms-overflow-style:none] [&::-webkit-scrollbar]:hidden">

              <button :for={sim <- @recommended} type="button" phx-click="open_item" phx-value-name={sim.name} phx-value-description={sim.description}
                  phx-value-price={sim.price} phx-value-image_url={sim.image_url} phx-target={@myself}
                  class="w-40 flex-shrink-0 bg-gray-50 rounded-xl p-2.5 text-left cursor-pointer">
                  <div class="h-28 flex items-center justify-center my-2 overflow-hidden">
                    <img :if={sim.image_url != ""} src={sim.image_url} alt={sim.name} class="w-full h-full object-cover rounded-lg" />
                  </div>
                  <p class="text-xs font-bold text-gray-900">
                    {sim.price in [nil, ""] && "N/A" || "$#{sim.price}"}
                  </p>
                  <p class="text-[11px] text-gray-700 line-clamp-2 mt-0.5">{sim.name}</p>
                </button>
            </div>
          </div>

          <%!-- 3. Disclaimer --%>
          <div class="pt-4 border-t border-gray-100 text-[11px] text-black space-y-1">
            <p>Please Note:</p>
            <p>Product details shown here may not be completely current or accurate. Always check the physical item packaging for the most up-to-date information, ingredient lists, and warnings.</p>
            <p>Catalog prices are set directly by the merchant and may differ from (or be higher than) in-store prices.</p>
          </div>
        </div>

        <%!-- Footer / Action Button --%>
        <div class="px-4 pt-5 pb-4 bg-white border-t border-gray-100">
          <button phx-click="add" phx-target={@myself} disabled={@added}
            class="w-full bg-orange-500 hover:bg-orange-600 text-white font-bold py-3.5 px-4 rounded-xl transition duration-150 flex items-center justify-center text-[15px] cursor-pointer disabled:cursor-not-allowed disabled:opacity-70">
            <%= cond do %>
              <% @item[:from_cart] && @added -> %>Cart updated!
              <% @item[:from_cart] -> %>Update cart • ${price_times(@item.price, @qty)}
              <% @added -> %>Added to Order!
              <% true -> %>Add {@qty} to cart • ${price_times(@item.price, @qty)}
            <% end %>
          </button>
        </div>
      </div>
    </div>
  </div>
  """
end



  # @impl true
  # def handle_event("close", _params, socket) do
  #   send(self(), {:item_modal_closed})
  #   {:noreply, socket}
  # end

  # @impl true
  # def handle_event("close", _params, socket) do
  #   # Sends message to GStoreLive to set @selected_item = nil
  #   send(self(), :close_item_modal)
  #   {:noreply, socket}
  # end

  @impl true
  def handle_event("close", _params, socket) do
    IO.inspect(">>> 1. GItemModal received close click")
    send(self(), :close_item_modal)
    {:noreply, socket}
  end

  def handle_event("set_qty", %{"qty" => "custom"}, socket) do
    {:noreply, assign(socket, custom_mode: true, custom_value: "")}
  end
  def handle_event("set_qty", %{"qty" => qty}, socket) do
    {:noreply, assign(socket, custom_mode: false, qty: String.to_integer(qty))}
  end

  def handle_event("set_custom_qty", %{"value" => value}, socket) do
    qty = case Integer.parse(value) do
      {n, _} when n > 0 -> n
      _ -> socket.assigns.qty
    end
    {:noreply, assign(socket, custom_value: value, qty: qty)}
  end

  def handle_event("add", _params, socket) do
    %{item: item, qty: qty} = socket.assigns

    if item[:from_cart] do
      send(self(), {:item_qty_updated, item.product_key, qty})
    else
      send(self(), {:item_added_to_cart, item, qty})
    end

    {:noreply, assign(socket, added: true)}
  end

  # def handle_event("open_item", params, socket) do
  #   item = %{
  #     name: params["name"], description: params["description"],
  #     price: params["price"], image_url: params["image_url"]
  #   }
  #   {:noreply, assign(socket, item: item, qty: 1, custom_mode: false, added: false)}
  # end

  # def handle_event("open_item", params, socket) do
  #   IO.inspect(params, label: ">>> OPEN_ITEM PARAMS")
  #   item = %{name: params["name"], description: params["description"], price: params["price"], image_url: params["image_url"]}
  #   {:noreply, assign(socket, :selected_item, item)}
  # end

  @impl true
  def handle_event("open_item", params, socket) do
    item = %{
      name: params["name"],
      description: params["description"],
      price: params["price"],
      image_url: params["image_url"]
    }

    send(self(), {:open_item_modal, item})
    {:noreply, socket}
  end



  # defp price_times(price, _qty) when price in [nil, ""], do: "0.00"
  # defp price_times(price, qty) do
  #   Decimal.mult(Decimal.new(to_string(price)), qty) |> Decimal.round(2)
  # end

  defp price_times(price, _qty) when price in [nil, "", "nil"], do: "0.00"
  defp price_times(price, qty) do
    case Decimal.parse(to_string(price)) do
      {decimal, _} ->
        decimal
        |> Decimal.mult(qty)
        |> Decimal.round(2)
        |> Decimal.to_string()

      :error ->
        "0.00"
    end
  end
end
