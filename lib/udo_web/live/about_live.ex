defmodule UdoWeb.AboutLive do
  use UdoWeb, :live_view


  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, cart_count: 0, current_address: nil), layout: {UdoWeb.Layouts, :app}}
  end



  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-12">
      <h1 class="text-3xl font-bold text-black">Welcome to your about us </h1>
      <p class="mt-2 text-gray-600">It’s all about putting control back into the hands of the people actually doing the work.</p>
    </div>
    """
  end

  # @impl true
  # def handle_info({:select_address, address}, socket) do
  #   {:noreply, assign(socket, current_address: address)}
  # end

  @impl true
  def handle_info({:update_select_address, address}, socket) do
    {:noreply, assign(socket, current_address: address)}
  end

end
