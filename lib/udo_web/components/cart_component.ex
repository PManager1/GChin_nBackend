defmodule UdoWeb.CartComponent do
  use UdoWeb, :live_component

  alias Phoenix.LiveView.JS

  @tip_options [15, 20, 30]

  @impl true
  def update(assigns, socket) do
  socket =
    socket
    |> assign(assigns)
    |> assign_new(:item_modal_brand_id, fn -> nil end)
    # Same tip buttons as checkout; the pick is passed to /checkout
    |> assign_new(:tip_pct, fn -> 15 end)
    # Dollar amount typed after tapping "Custom"
    |> assign_new(:custom_tip, fn -> Udo.Money.new("5.00") end)
    |> assign(:tip_options, @tip_options)


  # user_id = socket.assigns[:current_user_id]
  # brand_id = socket.assigns[:active_brand_id]

  # socket =
  #   if user_id do
  #     cart = brand_id && Udo.Carts.get_cart(user_id, brand_id)
  #     other_carts = Udo.Carts.list_active_carts(user_id) |> Enum.reject(&(&1.brand_id == brand_id))
  #     assign(socket, cart: cart, other_carts: other_carts, total_count: Udo.Carts.total_count(user_id))
  #   else
  #     assign(socket, cart: nil, other_carts: [], total_count: 0)
  #   end

  # {:ok, socket}
  # end

  user_id = socket.assigns[:current_user_id]
  brand_id = socket.assigns[:active_brand_id]

  socket =
    if user_id do
      active_carts = Udo.Carts.list_active_carts(user_id)

      # 1. Use brand_id if provided (e.g. GStoreLive)
      # 2. Otherwise fall back to the brand_id of the user's most recent active cart (e.g. HomeLive)
      effective_brand_id = brand_id || (List.first(active_carts) && List.first(active_carts).brand_id)

      cart = effective_brand_id && Udo.Carts.get_cart(user_id, effective_brand_id)
      other_carts = Enum.reject(active_carts, &(&1.brand_id == effective_brand_id))
      summary = Udo.Carts.calculate_summary(cart)

      assign(socket,
        active_brand_id: effective_brand_id, # <-- PERSIST EFFECTIVE BRAND ID
        cart: cart,
        summary: summary,
        unavailable: Udo.Carts.unavailable_ids(cart),
        other_carts: other_carts,
        total_count: Udo.Carts.total_count(user_id)
      )
    else
      assign(socket, cart: nil, other_carts: [], total_count: 0, unavailable: MapSet.new())
    end

    {:ok, socket}
  end


  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <!-- Backdrop: only present/clickable while open -->
      <div :if={@open}
        class="fixed inset-0 z-40 bg-black/40 lg:hidden"
        phx-click="close" phx-target={@myself}>
      </div>

      <!-- Panel: always in the DOM, slides via transform so it animates both ways -->
      <aside
        id="cart-drawer"
        data-open={@open}
        phx-window-keydown={@open && "close"}
        phx-key="Escape"
        phx-target={@myself}
        class={[
          "fixed top-0 right-0 bottom-0 z-50 w-full max-w-[30.24rem] bg-white shadow-2xl",
          "transform transition-transform duration-300 ease-out flex flex-col",
          @open && "translate-x-0" || "translate-x-full"
        ]}
      >

        <div class="flex items-center justify-between px-6 py-5 border-b border-gray-100 flex-shrink-0">
          <%!-- /gstore redirects restaurants & local businesses to /store --%>
          <.link :if={@cart} navigate={~p"/gstore/#{@cart.brand_id}"} title="Go to store" class="group flex items-center gap-3 min-w-0 cursor-pointer">
            <img :if={@cart.brand_logo_url} src={@cart.brand_logo_url} alt="" class="w-8 h-8 rounded-lg object-cover" />
            <div class="min-w-0">
              <h2 class="text-xl font-extrabold text-black truncate group-hover:text-orange-600 transition">{@cart.brand_name}</h2>
              <%!-- Mock address for now --%>
              <div class="text-xs text-gray-500 truncate">{@cart.brand_name} · 650 W Baltimore St</div>
            </div>
            <svg class="w-4 h-4 text-gray-400 group-hover:text-orange-600 flex-shrink-0 transition" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2.5"><path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" /></svg>
          </.link>
          <div :if={!@cart} class="min-w-0">
            <h2 class="text-xl font-extrabold text-black">Your Cart</h2>
            <div class="text-xs text-gray-500 truncate">650 W Baltimore St</div>
          </div>
          <button phx-click="close" phx-target={@myself} class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" /></svg>
          </button>
        </div>

        <div class="flex-1 overflow-y-auto">
          <%!-- Active Store Items --%>
          <div :if={@cart && @cart.items != []} class="space-y-3 p-4">
            <div :for={item <- @cart.items} class={["flex items-center gap-3 bg-gray-50 rounded-2xl p-3 border border-gray-100",
                MapSet.member?(@unavailable, item.id) && "opacity-50"]}>
              <img :if={item.image_url != ""} src={item.image_url} alt={item.name} class="w-14 h-14 object-contain bg-gray-50 rounded-lg flex-shrink-0" />

              <div class="flex-1 min-w-0">
                <%!-- Clickable only on pages that render GItemModal for this cart's store --%>
                <button :if={@cart.brand_id == @item_modal_brand_id} type="button" phx-click="open_item"
                  phx-value-key={item.product_key} phx-target={@myself}
                  class="block w-full text-left text-sm font-semibold text-gray-900 truncate hover:text-orange-600 hover:underline cursor-pointer">
                  {item.name}
                </button>
                <p :if={@cart.brand_id != @item_modal_brand_id} class="text-sm font-semibold text-gray-900 truncate">{item.name}</p>
                <p class="text-xs text-gray-500 line-clamp-2">{item.description}</p>
                <p class="text-xs font-extrabold text-orange-600 mt-1">${item.price}</p>
                <p :if={MapSet.member?(@unavailable, item.id)} class="text-xs font-semibold text-red-600 mt-1">No longer available</p>
              </div>

              <div class="flex items-center gap-2 flex-shrink-0">
                  <button type="button" phx-click="set_quantity" phx-value-key={item.product_key} phx-value-qty={item.quantity - 1} phx-target={@myself} class="w-7 h-7 rounded-full bg-white border border-gray-200 text-gray-700 hover:bg-gray-100 flex items-center justify-center font-bold text-sm shadow-2xs cursor-pointer">−</button>
                  <span class="text-xs font-bold text-gray-900 min-w-[12px] text-center">{item.quantity}</span>
                  <button type="button" phx-click="set_quantity" phx-value-key={item.product_key} phx-value-qty={item.quantity + 1} phx-target={@myself} class="w-7 h-7 rounded-full bg-white border border-gray-200 text-gray-700 hover:bg-gray-100 flex items-center justify-center font-bold text-sm shadow-2xs cursor-pointer">+</button>
                </div>

              <button type="button" phx-click="remove_item" phx-value-key={item.product_key} phx-target={@myself}
                class="text-gray-400 hover:text-red-500 flex-shrink-0 cursor-pointer" title="Remove">
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                  <path stroke-linecap="round" stroke-linejoin="round" d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
                </svg>
              </button>
            </div>
          </div>

          <div :if={!@cart || @cart.items == []} class="py-8 text-center text-gray-400">
            Your cart is empty.
          </div>
        </div>

        <%!-- Summary & Checkout Footer --%>
          <div :if={@cart && @cart.items != []} class="border-t border-gray-100 p-5 bg-white space-y-2 flex-shrink-0">
            <div class="flex justify-between text-xs text-gray-700 font-medium">
              <span>Subtotal ({@summary.item_count} items)</span>
              <span class="font-bold text-gray-900">${@summary.subtotal}</span>
            </div>
            <div class="flex justify-between text-xs text-gray-700 font-medium">
              <span>Delivery fee (estimate)</span>
              <span class="font-semibold text-gray-900">${@summary.delivery_fee}</span>
            </div>
            <div class="flex justify-between text-xs text-gray-700 font-medium">
              <span>Service fee</span>
              <span class="font-semibold text-gray-900">${@summary.service_fee}</span>
            </div>
            <div class="flex justify-between text-xs text-gray-700 font-medium">
              <span>Tax</span>
              <span id="cart-tax" class="font-semibold text-gray-500">Tax calculated at checkout</span>
            </div>
            <div class="rounded-xl bg-orange-50 p-3 mt-1">
              <div class="flex justify-between text-sm font-semibold text-gray-900">
                <span>Driver tip</span>
                <span>${tip_amount(@summary.subtotal, @tip_pct, @custom_tip)}</span>
              </div>
              <p class="text-xs text-gray-500 mt-0.5">100% goes to your driver.</p>
              <div class="grid grid-cols-4 gap-2 mt-2.5">
                <button :for={pct <- @tip_options} type="button" phx-click="set_tip" phx-value-pct={pct} phx-target={@myself}
                  class={["rounded-full py-1.5 text-sm font-semibold border cursor-pointer transition",
                    pct == @tip_pct && "bg-[#d93801] text-white border-[#d93801]",
                    pct != @tip_pct && "bg-white text-gray-700 border-gray-200 hover:border-orange-400"]}>
                  {pct}%
                </button>
                <button type="button" phx-click="set_tip" phx-value-pct="custom" phx-target={@myself}
                  class={["rounded-full py-1.5 text-sm font-semibold border cursor-pointer transition",
                    @tip_pct == "custom" && "bg-[#d93801] text-white border-[#d93801]",
                    @tip_pct != "custom" && "bg-white text-gray-700 border-gray-200 hover:border-orange-400"]}>
                  Custom
                </button>
              </div>
              <form :if={@tip_pct == "custom"} id="cart-custom-tip" phx-change="custom_tip" phx-submit="custom_tip" phx-target={@myself}
                class="mt-2.5 flex items-center gap-2">
                <label for="cart-custom-tip-input" class="text-sm font-semibold text-gray-600">Tip amount $</label>
                <input id="cart-custom-tip-input" name="amount" type="number" inputmode="decimal" min="0" step="0.01"
                  value={Udo.Money.to_string(@custom_tip)} phx-debounce="300"
                  class="w-28 rounded-lg border border-gray-300 bg-white px-3 py-1.5 text-sm focus:ring-2 focus:ring-orange-500 focus:outline-none" />
              </form>
            </div>
            <div class="flex justify-between items-center text-sm pt-2 font-bold text-gray-900">
              <div class="flex items-center gap-2">
                <span>Total before tax</span>
                <button type="button" phx-click="clear_cart" phx-target={@myself} class="text-xs font-semibold text-gray-400 hover:text-red-500 cursor-pointer underline">clear cart</button>
              </div>
              <span class="text-base font-extrabold">${Udo.Money.sum([@summary.total, tip_amount(@summary.subtotal, @tip_pct, @custom_tip)])}</span>
            </div>

            <button :if={MapSet.size(@unavailable) > 0} type="button" phx-click="remove_unavailable" phx-target={@myself}
              class="w-full mt-3 cursor-pointer rounded-2xl border border-red-200 bg-red-50 py-2.5 text-sm font-bold text-red-700 hover:bg-red-100">
              Remove unavailable items
            </button>

            <button
              type="button"
              disabled={MapSet.size(@unavailable) > 0}
              phx-click={Phoenix.LiveView.JS.navigate(~p"/checkout?#{checkout_params(@cart.brand_id, @tip_pct, @custom_tip)}")}
              class="w-full mt-3 cursor-pointer rounded-2xl bg-[#d93801] hover:bg-[#c23200] py-3.5 text-sm font-bold text-white shadow-md transition active:scale-[0.98] disabled:opacity-40 disabled:cursor-not-allowed"
            >
              Go to Checkout
            </button>
          </div>


        <!-- OTher carts -->
        <div :if={@other_carts != []} class="border-t border-gray-100 p-4">
        <p class="text-xs font-semibold text-gray-500 mb-2">Other Active Carts</p>
        <button :for={c <- @other_carts} type="button" phx-click={JS.navigate(~p"/gstore/#{c.brand_id}")}
          class="w-full flex items-center justify-between py-2 text-sm text-gray-700 hover:text-orange-600">
          <span>{c.brand_name}</span>
          <span>{c.item_count} items</span>
        </button>
      </div>

      </aside>
    </div>
    """
  end

  # @impl true
  # def handle_event("close", _params, socket) do
  #   send(self(), {:cart_closed})
  #   {:noreply, socket}
  # end

  # @impl true
  # def handle_event("close", _params, socket) do
  #   send_update(UdoWeb.HeaderComponent, id: "global-header", cart_open: false)
  #   {:noreply, socket}
  # end

  @impl true
  def handle_event("close", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", cart_open: false)
    {:noreply, assign(socket, open: false, cart_open: false)}
  end


  def handle_event("set_tip", %{"pct" => "custom"}, socket), do: {:noreply, assign(socket, tip_pct: "custom")}

  def handle_event("set_tip", %{"pct" => pct}, socket) do
    case Integer.parse(pct) do
      {pct, ""} when pct in @tip_options -> {:noreply, assign(socket, tip_pct: pct)}
      _ -> {:noreply, socket}
    end
  end

  # Typed tip: an empty box counts as $0; letters or a minus amount are ignored.
  def handle_event("custom_tip", %{"amount" => amount}, socket) do
    case Decimal.parse(if(String.trim(amount) == "", do: "0", else: amount)) do
      {d, ""} -> if Decimal.negative?(d), do: {:noreply, socket}, else: {:noreply, assign(socket, custom_tip: Udo.Money.new(d))}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("set_quantity", %{"key" => key, "qty" => qty}, socket) do
    qty = String.to_integer(qty)
    Udo.Carts.set_quantity(socket.assigns.current_user_id, socket.assigns.active_brand_id, key, qty)
    {:noreply, refresh_cart(socket)}
  end

  # One tap removes every line the store no longer sells.
  def handle_event("remove_unavailable", _params, socket) do
    %{current_user_id: user_id, cart: cart, unavailable: unavailable} = socket.assigns

    for item <- (cart && cart.items) || [], MapSet.member?(unavailable, item.id) do
      Udo.Carts.set_quantity(user_id, cart.brand_id, item.product_key, 0)
    end

    {:noreply, refresh_cart(socket)}
  end

  def handle_event("remove_item", %{"key" => key}, socket) do
    Udo.Carts.set_quantity(socket.assigns.current_user_id, socket.assigns.active_brand_id, key, 0)
    # send(self(), {:cart_updated, socket.assigns.brand_id})   # 👈 add
    {:noreply, refresh_cart(socket)}
  end

  # Opens UdoWeb.GItemModal on the host LiveView (handled in GStoreCartHandlers)
  def handle_event("open_item", %{"key" => key}, socket) do
    case socket.assigns.cart && Enum.find(socket.assigns.cart.items, &(&1.product_key == key)) do
      nil ->
        {:noreply, socket}

      ci ->
        send(self(), {:open_item_modal, %{
          name: ci.name,
          description: ci.description,
          price: ci.price,
          image_url: ci.image_url || "",
          product_key: ci.product_key,
          quantity: ci.quantity,
          from_cart: true
        }})

        {:noreply, socket}
    end
  end



  def handle_event("clear_cart", _params, socket) do
    user_id = socket.assigns.current_user_id
    brand_id = socket.assigns.active_brand_id

    if user_id && brand_id do
      Udo.Carts.clear_cart(user_id, brand_id)
    end

    {:noreply, refresh_cart(socket)}
  end

  # Tip in dollars (rounded to cents): the typed amount, or a percent of the subtotal.
  defp tip_amount(_subtotal, "custom", custom_tip), do: custom_tip

  defp tip_amount(subtotal, pct, _custom_tip),
    do: subtotal |> Udo.Money.new() |> Decimal.mult(pct) |> Decimal.div(100) |> Udo.Money.new()

  # Checkout opens with the same tip (CheckoutLive reads tip and tip_amount).
  defp checkout_params(brand_id, "custom", custom_tip),
    do: [brand_id: brand_id, tip: "custom", tip_amount: Udo.Money.to_string(custom_tip)]

  defp checkout_params(brand_id, pct, _custom_tip), do: [brand_id: brand_id, tip: pct]

  defp refresh_cart(socket) do
    user_id = socket.assigns.current_user_id
    active_carts = Udo.Carts.list_active_carts(user_id)

    brand_id =
      socket.assigns[:active_brand_id] ||
        (socket.assigns[:cart] && socket.assigns.cart.brand_id) ||
        (List.first(active_carts) && List.first(active_carts).brand_id)

    cart = brand_id && Udo.Carts.get_cart(user_id, brand_id)
    summary = Udo.Carts.calculate_summary(cart)
    other_carts = Enum.reject(active_carts, &(&1.brand_id == brand_id))

    send(self(), {:cart_updated, brand_id})
    send_update(UdoWeb.HeaderComponent, id: "global-header", refresh: true)

    assign(socket,
      active_brand_id: brand_id,
      cart: cart,
      summary: summary,
      unavailable: Udo.Carts.unavailable_ids(cart),
      other_carts: other_carts,
      total_count: summary.item_count
    )
  end



  alias Phoenix.LiveView.JS

  def open_cart(js \\ %JS{}) do
    js
    |> JS.remove_class("translate-x-full", to: "#cart-drawer")
    |> JS.add_class("lg:mr-[30.24rem]", to: "#page")
    |> JS.show(to: "#cart-backdrop",
        transition: {"ease-out duration-200", "opacity-0", "opacity-100"})
    |> JS.focus_first(to: "#cart-drawer")
  end

  def close_cart(js \\ %JS{}) do
    js
    |> JS.add_class("translate-x-full", to: "#cart-drawer")
    |> JS.remove_class("lg:mr-[30.24rem]", to: "#page")
    |> JS.hide(to: "#cart-backdrop",
        transition: {"ease-in duration-150", "opacity-100", "opacity-0"})
  end


end
