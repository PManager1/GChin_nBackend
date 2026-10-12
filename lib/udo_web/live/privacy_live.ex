defmodule UdoWeb.PrivacyLive do
  use UdoWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, cart_count: 0, current_address: nil, current_user: nil, show_footer: true), layout: {UdoWeb.Layouts, :app}}
  end


  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-12">
      <h1 class="text-2xl sm:text-3xl font-bold text-black">Welcome to your privacy page</h1>
      <p class="mt-2 text-gray-600">Your storefront and delivery marketplace is ready.</p>
    </div>
    """
  end
end
