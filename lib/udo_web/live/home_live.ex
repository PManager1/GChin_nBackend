defmodule UdoWeb.HomeLive do
  use UdoWeb, :live_view



  # @impl true
  # def mount(_params, _session, socket) do
  #   # Remove the manual token lookup here since on_mount already populated socket.assigns.current_user
  #   {:ok,
  #   assign(socket,
  #     cart_count: 0,
  #     current_address: "123 Main St",
  #     cart_open: false
  #   ), layout: {UdoWeb.Layouts, :app}}
  # end

  @impl true
  def mount(_params, _session, socket) do
    current_user = socket.assigns[:current_user]

    current_address =
      if current_user do
        case Udo.Addresses.get_default_address(current_user.id) do
          nil -> "Select Location"
          address -> address.display
        end
      else
        "Select Location"
      end

    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: current_address,
       cart_open: false
     ), layout: {UdoWeb.Layouts, :app}}
  end




  # def on_mount(:default, _params, session, socket) do
  #   # 1. Get current user from session token
  #   current_user = get_session(session, :user_token) # or however you track auth

  #   # 2. Fetch their active address from the database
  #   # current_address = Udo.Accounts.get_user_address(current_user)
  #   current_address = "123 Main St" # Mock for now

  #   {:cont,
  #    assign(socket,
  #      current_user: current_user,
  #      current_address: current_address,
  #      cart_count: 0
  #    )}
  # end



  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-12">
      <h1 class="text-3xl font-bold text-black">Welcome to U-DO</h1>
      <p class="mt-2 text-gray-600">Your storefront and delivery marketplace is ready.</p>
    </div>
    """
  end

  @impl true
  # def handle_event("toggle_cart", _params, socket) do
  #   {:noreply, assign(socket, cart_open: !socket.assigns.cart_open)}
  # end

  def handle_event("toggle_cart", _params, socket) do
    new_state = !socket.assigns[:cart_open]

    send_update(UdoWeb.CartComponent,
      id: "cart-sidebar",
      open: new_state,
      current_user_id: socket.assigns[:current_user] && socket.assigns.current_user.id,
      active_brand_id: socket.assigns[:brand_id]
    )

    {:noreply, assign(socket, cart_open: new_state)}
  end

  @impl true
  def handle_event("close_cart", _params, socket) do
    {:noreply, assign(socket, cart_open: false)}
  end

  @impl true
  def handle_info({:update_select_address, address}, socket) do
    {:noreply, assign(socket, current_address: address)}
  end


  @impl true
    def handle_info({:address_selected, address}, socket) do
      {:noreply,
      socket
      |> assign(:current_address, address.display)
      |> assign(:show_address_modal, false)}
    end


    @impl true
    def handle_info({:cart_updated, _brand_id}, socket) do
      user_id = socket.assigns.current_user && socket.assigns.current_user.id
      cart_count = (user_id && Udo.Carts.total_count(user_id)) || 0

      # Tell header to refresh its badge count
      send_update(UdoWeb.HeaderComponent, id: "global-header", refresh: true)

      {:noreply, assign(socket, cart_count: cart_count)}
    end

end
