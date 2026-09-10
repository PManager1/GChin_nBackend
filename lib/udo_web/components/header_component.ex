defmodule UdoWeb.HeaderComponent do
  use UdoWeb, :live_component


  # @impl true
  # def mount(socket) do
  #   {:ok,
  #    assign(socket,
  #      show_address_modal: false,
  #      show_signin_modal: false,
  #      show_signup_modal: false,
  #      auth_stage: :entry,
  #      auth_mode: :phone,
  #      phone: "",
  #      email: "",
  #      otp: ["", "", "", "", "", ""],
  #      loading: false,
  #      message: nil
  #    )}
  # end


@impl true
def update(assigns, socket) do
  socket = assign(socket, assigns)
  user = socket.assigns[:current_user]

  default_addr = user && Udo.Addresses.get_default_address(user.id)

  current_address =
    socket.assigns[:current_address] ||
      (default_addr && default_addr.display) ||
      "Please input your address."

  {:ok,
   socket
   # Auth & Modal State Defaults
   |> assign_new(:show_signin_modal, fn -> false end)
   |> assign_new(:show_signup_modal, fn -> false end)
   |> assign_new(:show_address_modal, fn -> false end)
   |> assign_new(:show_schedule_modal, fn -> false end)
   |> assign_new(:show_cart, fn -> false end)
   |> assign_new(:cart_open, fn -> false end)
   |> assign_new(:sidebar_open, fn -> false end)
   |> assign_new(:delivery_mode, fn -> :delivery end)
   |> assign_new(:saved_addresses, fn -> [] end)
   |> assign_new(:phone_error, fn -> false end)
   |> assign_new(:auth_stage, fn -> :entry end)
   |> assign_new(:auth_mode, fn -> :phone end)
   |> assign_new(:phone, fn -> "" end)
   |> assign_new(:email, fn -> "" end)
   |> assign_new(:otp, fn -> ["", "", "", "", "", ""] end)
   |> assign_new(:loading, fn -> false end)
   |> assign_new(:message, fn -> nil end)
   |> assign_new(:cart_count, fn -> 0 end)
   # Active Address
   |> assign(current_address: current_address)}
end


 @impl true
def render(assigns) do
  ~H"""
  <div>
    <header class="sticky top-0 z-50 border-b border-gray-200 bg-white/85 shadow-sm backdrop-blur-md transition-all duration-300">
      <div class="mx-auto flex h-16 max-w-7xl items-center gap-4 px-4 sm:px-6">

        <button
          type="button"
          phx-click="toggle_sidebar"
          phx-target={@myself}
          class="-ml-2 p-2 rounded-lg text-gray-700 hover:bg-gray-100 hover:text-orange-500 transition cursor-pointer"
        >
          <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M4 6h16M4 12h16M4 18h16" />
          </svg>
        </button>

        <!-- Logo + Search -->
        <div class="flex items-center gap-6 flex-1 max-w-xl">
          <.link navigate={~p"/"} class="text-2xl font-bold tracking-tight shrink-0">
            <span class="text-orange-500">U-</span><span class="text-gray-800">DO</span>
          </.link>

          <div class="flex-1 hidden sm:block">
            <.live_component module={UdoWeb.SearchBar} id="search-bar" />
          </div>
        </div>

        <!-- Delivery / Pickup toggle -->
        <div class="font-['Nunito'] grid flex-shrink-0 cursor-pointer grid-cols-2 gap-0.5 rounded-full border border-gray-200 bg-gray-100 p-0.5 shadow-inner">
          <button
            type="button"
            phx-click="set_delivery_mode"
            phx-target={@myself}
            phx-value-mode="delivery"
            class={[
              "cursor-pointer rounded-full px-4 py-2 text-center text-xs font-semibold transition-all duration-200",
              if(@delivery_mode == :delivery, do: "bg-white text-orange-600 shadow-sm", else: "text-gray-500 hover:text-gray-700")
            ]}
          >
            Delivery
          </button>
          <button
            type="button"
            phx-click="set_delivery_mode"
            phx-target={@myself}
            phx-value-mode="pickup"
            class={[
              "cursor-pointer rounded-full px-4 py-2 text-center text-xs font-semibold transition-all duration-200",
              if(@delivery_mode == :pickup, do: "bg-white text-orange-600 shadow-sm", else: "text-gray-500 hover:text-gray-700")
            ]}
          >
            Pickup
          </button>
        </div>

        <!-- Delivery Address / Schedule -->
        <div class="inline-flex h-10 min-w-[280px] flex-shrink-0 items-center rounded-full bg-gray-100 p-1">
          <button
            type="button"
            phx-click="open_address_modal"
            phx-target={@myself}
            class="flex min-w-0 flex-shrink-0 cursor-pointer items-center gap-1.5 rounded-full px-3 py-1.5 text-sm whitespace-nowrap transition-colors duration-150 ease-in-out hover:bg-white hover:shadow-sm"
          >
            <svg class="h-4 w-4 flex-shrink-0 text-gray-600" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17.657 16.657L13.414 20.9a1.998 1.998 0 01-2.827 0l-4.244-4.243a8 8 0 1111.314 0z" />
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 11a3 3 0 11-6 0 3 3 0 016 0z" />
            </svg>
            <span class="max-w-[140px] truncate text-gray-900 lg:max-w-[180px]">
              {assigns[:current_address] || assigns[:delivery_address] || "Please input your address."}
            </span>
            <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
            </svg>
          </button>

          <span class="pointer-events-none my-1 w-px flex-shrink-0 self-stretch bg-gray-300" aria-hidden="true"></span>

          <button
            type="button"
            phx-click="open_schedule"
            phx-target={@myself}
            class="flex min-w-0 flex-shrink-0 cursor-pointer items-center gap-1 rounded-full px-3 py-1.5 text-sm font-semibold whitespace-nowrap text-orange-600 transition-colors duration-150 ease-in-out hover:bg-white hover:shadow-sm"
          >
            <span class="truncate">{assigns[:delivery_eta] || "Schedule Delivery"}</span>
            <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
            </svg>
          </button>
        </div>

        <!-- Cart -->
        <div class="flex items-center flex-shrink-0">
          <button type="button" phx-click="open_cart" phx-target={@myself}
            class="relative p-2.5 rounded-full text-gray-600 hover:bg-gray-100 hover:text-orange-500 transition cursor-pointer">
            <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.293 2.293c-.63.63-.184 1.707.707 1.707H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z" />
            </svg>
            <span :if={@cart_count > 0} class="absolute top-0.5 right-0.5 bg-red-500 text-white text-[10px] font-bold rounded-full h-4 w-4 flex items-center justify-center">
              {@cart_count > 99 && "99+" || @cart_count}
            </span>
          </button>

        </div>

        <!-- Account -->
        <div class="relative flex-shrink-0">
          <%= if @current_user do %>
            <button type="button" phx-click="toggle_user_dropdown" phx-target={@myself}
              class="flex cursor-pointer items-center gap-2 rounded-full border border-gray-200 px-2 py-1.5 transition hover:bg-gray-100">
              <div class="flex h-7 w-7 items-center justify-center rounded-full bg-orange-500 text-xs font-semibold text-white">
                {user_initials(@current_user)}
              </div>
              <svg class="h-3 w-3 text-gray-500" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
              </svg>
            </button>

            <div :if={assigns[:show_user_dropdown]}
              class="absolute right-0 z-50 mt-2 w-56 overflow-hidden rounded-2xl border border-gray-200 bg-white shadow-2xl">
              <div class="border-b border-gray-100 px-4 py-3">
                <p class="text-sm font-semibold text-gray-900 truncate">{@current_user.phone || @current_user.email}</p>
              </div>
              <div class="py-1">
                <.link href={~p"/profile"} class="block px-4 py-2.5 text-sm text-gray-700 hover:bg-gray-50">Profile</.link>
                <.link href={~p"/settings"} class="block px-4 py-2.5 text-sm text-gray-700 hover:bg-gray-50">Settings</.link>
              </div>
              <div class="border-t border-gray-100">
                <.link href={~p"/session"} method="delete" class="block px-4 py-2.5 text-sm text-red-600 hover:bg-gray-50">Sign out</.link>
              </div>
            </div>
          <% else %>
            <div class="flex items-center gap-2">
              <button type="button" phx-click="open_signin_modal" phx-target={@myself}
                class="text-sm font-semibold text-black hover:text-orange-500 transition px-3 py-2 cursor-pointer">
                Sign In
              </button>

              <button type="button" phx-click="open_signup_modal" phx-target={@myself}
                class="rounded-full bg-orange-500 hover:bg-orange-600 text-white text-sm font-bold px-4 py-1.5 transition cursor-pointer">
                Sign Up
              </button>
            </div>
          <% end %>
        </div>

      </div>
    </header>

    <!-- LEFT SIDEBAR -->
    <div class={"fixed top-20 left-0 bottom-0 z-50 w-72 bg-white shadow-xl transform transition-transform duration-200 ease-out " <> if(@sidebar_open, do: "translate-x-0", else: "-translate-x-full")}>
      <div class="p-6 space-y-2">
        <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl bg-orange-50 text-orange-600 font-semibold text-base transition">
          <span class="text-xl">🏠</span><span>Home</span>
        </.link>
        <.link navigate={~p"/grocery"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🛒</span><span>Grocery</span>
        </.link>
        <.link navigate={~p"/retail"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🛍️</span><span>Retail</span>
        </.link>
        <.link navigate={~p"/convenience"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">⏱️</span><span>Convenience</span>
        </.link>
        <.link navigate={~p"/browse"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🔍</span><span>Browse All</span>
        </.link>
      </div>
    </div>

    <!-- SIGN IN MODAL start 192 & ends at 322  (unchanged logic, not shown here for brevity — keep exactly as-is) -->

    <.live_component module={UdoWeb.SigninModal} id="signin-modal" open={@show_signin_modal} />

    <.live_component module={UdoWeb.SignupModal} id="signup-modal" open={@show_signup_modal} />

    <.live_component module={UdoWeb.CartComponent} id="cart-sidebar" open={@cart_open} cart_count={@cart_count} current_user_id={@current_user && @current_user.id}
  active_brand_id={assigns[:active_brand_id]} />
    <.live_component module={UdoWeb.ScheduleModal} id="schedule-modal" open={@show_schedule_modal} />

    <.live_component
        module={UdoWeb.AddressModal}
        id="address-modal"
        open={@show_address_modal}
        saved_addresses={@saved_addresses}
        current_user_id={@current_user && @current_user.id}
      />

  </div>
  """
end

defp user_initials(%{first_name: f, last_name: l}) when is_binary(f) or is_binary(l) do
  [f, l]
  |> Enum.reject(&(&1 in [nil, ""]))
  |> Enum.map(&String.first/1)
  |> Enum.join()
  |> then(&(&1 != "" && String.upcase(&1) || "U"))
end
defp user_initials(%{phone: phone}) when is_binary(phone), do: String.slice(phone, -2, 2)
defp user_initials(_), do: "U"


  # SIGN IN start



  @impl true
  def handle_event("toggle_user_dropdown", _params, socket) do
    current = socket.assigns[:show_user_dropdown] || false
    {:noreply, assign(socket, show_user_dropdown: !current)}
  end


  @impl true
  def handle_event("open_signin_modal", _params, socket) do
    {:noreply, assign(socket, show_signin_modal: true, auth_stage: :entry, message: nil)}
  end

  @impl true
  def handle_event("open_signup_modal", _params, socket) do
      {:noreply, assign(socket, show_signup_modal: true, show_signin_modal: false)}
   end

  # @impl true
  # def handle_event("close_signin_modal", _params, socket) do
  #   {:noreply, assign(socket, show_signin_modal: false, message: nil)}
  # end

  # @impl true
  # def handle_event("close_signin_modal", _params, socket) do
  #   {:noreply, assign(socket, show_signin_modal: false, message: nil, auth_stage: :entry)}
  # end

  # defp parse_mode("phone"), do: {:ok, :phone}
  # defp parse_mode("email"), do: {:ok, :email}
  # defp parse_mode(_), do: {:error, :invalid}

  defp parse_stage("entry"), do: {:ok, :entry}
  defp parse_stage("otp"), do: {:ok, :otp}
  defp parse_stage(_), do: {:error, :invalid}



  # SIGN IN end

# SCHEDULE MODAL START



  # @impl true
  # def handle_event("open_schedule_modal", _params, socket) do
  #   {:noreply, assign(socket, show_schedule_modal: true)}
  # end

  @impl true
    def handle_event("open_schedule", _, socket) do
      {:noreply, assign(socket, show_schedule_modal: true)}
    end

# SCHEDULE MODAL END

# CART START
  @impl true
  def handle_event("open_cart", _params, socket) do
    {:noreply, assign(socket, :cart_open, true)}
  end

  @impl true
  def handle_info({:cart_closed}, socket) do
    {:noreply, assign(socket, :cart_open, false)}
  end

# new ends
  # @impl true
  # def handle_event("toggle_cart", _params, socket) do
  #   {:noreply, assign(socket, show_cart: !socket.assigns.show_cart)}
  # end

  # @impl true
  # def handle_event("close_cart", _params, socket) do
  #   {:noreply, assign(socket, show_cart: false)}
  # end

#  cart end

  @impl true
  def handle_event("set_delivery_mode", %{"mode" => mode}, socket) do
    {:noreply, assign(socket, delivery_mode: String.to_existing_atom(mode))}
  end

  # left sidebar start

  @impl true
  def handle_event("toggle_sidebar", _params, socket) do
    {:noreply, assign(socket, sidebar_open: !socket.assigns.sidebar_open)}
  end

  @impl true
  def handle_event("close_sidebar", _params, socket) do
    {:noreply, assign(socket, sidebar_open: false)}
  end

  # left sidebar end

# def update(assigns, socket): This is the mandatory callback function invoked whenever
# the parent view sends new data (assigns) down to this LiveComponent before it renders.

  @impl true
  # def update(assigns, socket) do
  #   {:ok,
  #     socket
  #     |> assign(assigns)
  #     |> assign_new(:delivery_mode, fn -> :delivery end)
  #     |> assign_new(:saved_addresses, fn -> [] end)
  #     |> assign_new(:sidebar_open, fn -> false end)
  #     |> assign_new(:show_cart, fn -> false end)
  #     |> assign_new(:show_address_modal, fn -> false end)
  #     |> assign_new(:show_schedule_modal, fn -> false end)
  #     |> assign_new(:phone_error, fn -> false end)
  #     |> assign_new(:cart_open, fn -> false end)
  #   }
  # end
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    # user_id = socket.assigns[:current_user] && socket.assigns[:current_user].id
    user = socket.assigns[:current_user]
    user_id = user && user.id

    # cart_count = if user_id, do: Udo.Carts.total_count(user_id), else: 0


    brand_id = socket.assigns[:active_brand_id]
    # cart_count = user_id && Udo.Carts.count_for_brand(user_id, brand_id)
    # 1. Guarantee cart_count is an integer (0) instead of nil when logged out or missing brand_id
    # Calculate count based on whether a specific brand is set or fallback to total count
    cart_count =
      cond do
        is_nil(user_id) ->
          0

        not is_nil(brand_id) ->
          Udo.Carts.count_for_brand(user_id, brand_id) || 0

        true ->
          Udo.Carts.total_count(user_id) || 0
      end

    # 2. Fallback lookup for current_address
    # current_address =
    #   socket.assigns[:current_address] ||
    #     socket.assigns[:delivery_address] ||
    #     (user && user.profile && user.profile.address) ||
    #     "Please input your address."

    # Replace your current_address assignment with this:
    current_address =
      socket.assigns[:current_address] ||
        socket.assigns[:delivery_address] ||
        (user && Ecto.assoc_loaded?(user.profile) && user.profile && user.profile.address) ||
        "Please input your address."



    {:ok,
      socket
      |> assign_new(:delivery_mode, fn -> :delivery end)
      |> assign_new(:saved_addresses, fn -> [] end)
      |> assign_new(:sidebar_open, fn -> false end)
      |> assign_new(:show_cart, fn -> false end)
      |> assign_new(:show_address_modal, fn -> false end)
      |> assign_new(:show_schedule_modal, fn -> false end)
      |> assign_new(:phone_error, fn -> false end)
      |> assign_new(:cart_open, fn -> false end)
      # |> assign(cart_count: cart_count)
      |> assign(cart_count: cart_count, current_address: current_address)
    }
  end


  @impl true
  def handle_event("open_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: true, address_query: "", address_suggestions: [])}
  end

  @impl true
  def handle_event("close_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: false, address_suggestions: [])}
  end

  # @impl true
  # def handle_event("clear_query", _, socket) do
  #   {:noreply, assign(socket, address_query: "", address_suggestions: [])}
  # end

  # @impl true
  # def handle_event("search_address", %{"value" => query}, socket) do
  #   suggestions =
  #     if String.length(query) > 1 do
  #       [
  #         "#{query} - Washington, DC, USA",
  #         "#{query} Avenue, Washington, DC",
  #         "#{query} Street NW, Washington, DC"
  #       ]
  #     else
  #       []
  #     end

  #   {:noreply, assign(socket, address_query: query, address_suggestions: suggestions)}
  # end



  # @impl true
  # def handle_event("update_select_address", %{"address" => address}, socket) do
  #   send(self(), {:update_select_address, address})
  #   {:noreply, assign(socket, show_address_modal: false, address_query: "", address_suggestions: [])}
  # end

  # @impl true
  # def handle_event("select_saved_address", %{"address" => address}, socket) do
  #   {:noreply, assign(socket, current_address: address, show_address_modal: false, address_query: "", address_suggestions: [])}
  # end
end
