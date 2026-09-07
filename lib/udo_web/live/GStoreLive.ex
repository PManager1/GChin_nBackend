defmodule UdoWeb.GStoreLive do
  use UdoWeb, :live_view
  import UdoWeb.CategoryRibbon

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    brand_result = Udo.BrandSearchAPI.get_brand(id)
    IO.inspect(brand_result, label: ">>> BRAND SEARCH RESULT")

    brand =
      case brand_result do
        {:ok, data} -> data
        {:error, reason} ->
          IO.inspect(reason, label: ">>> BRAND FETCH ERROR")
          nil
      end

    {:ok, assign(socket, brand: brand, brand_id: id, cart_count: 0), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-6 sm:px-6">
      <%!-- Store Brand Header --%>
      <div class="mb-6 flex items-center gap-4">
        <img
          :if={@brand && @brand["logoUrl"]}
          src={@brand["logoUrl"]}
          alt={@brand && @brand["name"]}
          class="w-16 h-16 rounded-xl object-contain border border-gray-200 p-1 bg-white shadow-sm"
        />
        <div>
          <h1 class="text-3xl font-bold text-gray-900">
            {@brand && @brand["name"] || "Store"}
          </h1>
          <p class="text-sm text-gray-500 mt-1">Full storefront coming soon.</p>
        </div>
      </div>

      <%!-- Category Ribbon --%>
      <.category_ribbon brand_id={@brand_id} />

      <%!-- Main Store Grid / Content Placeholder --%>
      <div class="py-12 text-center text-gray-400">
        Select a category above to browse products.
      </div>
    </div>
    """
  end

  @impl true
  def handle_info({:update_select_address, address}, socket) do
    {:noreply, assign(socket, current_address: address)}
  end
end
