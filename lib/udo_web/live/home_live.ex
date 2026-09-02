defmodule UdoWeb.HomeLive do
  use UdoWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: "123 Main St",
       current_user: nil,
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
  def handle_event("toggle_cart", _params, socket) do
    {:noreply, assign(socket, cart_open: !socket.assigns.cart_open)}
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
  def handle_info({:update_select_address, address}, socket) do
    current_user = socket.assigns.current_user

    # 1. Save to database via your Accounts/Users context
    # Udo.Accounts.update_user_address(current_user, address)

    # 2. Update socket assigns so the header instantly reflects the change
    {:noreply, assign(socket, current_address: address)}
  end



end
