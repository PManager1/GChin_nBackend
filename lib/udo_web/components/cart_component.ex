defmodule UdoWeb.CartComponent do
  use UdoWeb, :live_component

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:open, fn -> false end)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <!-- Backdrop: only present/clickable while open -->
      <div :if={@open}
        class="fixed inset-0 z-40  transition-opacity"
        phx-click="close" phx-target={@myself}>
      </div>

      <!-- Panel: always in the DOM, slides via transform so it animates both ways -->
      <aside
        class={[
          "fixed top-0 right-0 bottom-0 z-50 w-full max-w-md bg-white shadow-2xl",
          "transform transition-transform duration-300 ease-out flex flex-col",
          @open && "translate-x-0" || "translate-x-full"
        ]}
      >
        <div class="flex items-center justify-between px-6 py-5 border-b border-gray-100 flex-shrink-0">
          <h2 class="text-xl font-extrabold text-black">Your Cart</h2>
          <button phx-click="close" phx-target={@myself}
            class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
            </svg>
          </button>
        </div>


        <div class="flex-1 overflow-y-auto px-6 py-4">
          <div :if={@cart_count == 0} class="flex flex-col items-center justify-center h-full p-6 text-center">
            <div class="mb-4 text-5xl">🛒</div>
            <h3 class="font-semibold text-gray-900 text-lg">Your cart is empty</h3>
            <p class="text-gray-500 text-sm mt-1 mb-6">Add items from a store to get started</p>
            <.link navigate={~p"/stores"} class="bg-[#B7410E] text-white px-4 py-2 rounded-full font-medium transition cursor-pointer">
              Browse stores
            </.link>
          </div>

          <div :if={@cart_count > 0}>
            <!-- Actual cart items will go here -->
          </div>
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

  @impl true
  def handle_event("close", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", cart_open: false)
    {:noreply, socket}
  end


end
