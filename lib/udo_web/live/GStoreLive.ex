defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  import UdoWeb.CategoryRibbon


  on_mount {UdoWeb.UserAuth, :mount_current_user}

  # @impl true
  # def mount(_params, _session, socket) do
  #   {:ok, assign(socket, cart_count: 0, current_address: nil), layout: {UdoWeb.Layouts, :app}}
  # end


  @impl true
  def mount(%{"id" => id}, _session, socket) do
    brand =
      case Udo.BrandSearchAPI.get_brand(id) do
        {:ok, data} -> data
        {:error, _} -> nil
      end

    {:ok, assign(socket, brand: brand, brand_id: id, cart_count: 0), layout: {UdoWeb.Layouts, :app}}
  end



  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-12">
      <h1 class="text-3xl font-bold text-black">Welcome to your GStoreLive </h1>
      <p class="mt-2 text-gray-600">Your storefront and delivery marketplace is ready.</p>
    </div>
    """
  end

  # @impl true
  # def render(assigns) do
  #   ~H"""
  #   <.page_header title={@brand && @brand["name"] || "Store"} subtitle="Full storefront coming soon." />
  #   """
  # end



  @impl true
  def handle_info({:update_select_address, address}, socket) do
    {:noreply, assign(socket, current_address: address)}
  end

end



  # @impl true
  # def handle_info({:select_address, address}, socket) do
  #   {:noreply, assign(socket, current_address: address)}
  # end
