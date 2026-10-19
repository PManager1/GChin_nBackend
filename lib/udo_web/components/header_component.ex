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
  user_id = user && user.id

  default_addr = user_id && Udo.Addresses.get_default_address(user_id)

  cart_count = if user_id, do: Udo.Carts.total_count(user_id), else: 0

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
   |> assign_new(:mobile_search_open, fn -> false end)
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
  #  |> assign_new(:cart_count, fn -> 0 end)

  # Compute the total items across all carts for the logged-in user


   # Active Address
  #  |> assign(current_address: current_address)}
    |> assign(current_address: current_address, current_user_id: user_id, cart_count: cart_count)
    |> assign(show_open_app: UdoWeb.Api.AppConfigController.open_app_enabled?())}
end


 @impl true
def render(assigns) do
  ~H"""
  <div>
    <header id="site-header" class="sticky top-0 z-50 border-b border-gray-200 bg-white/85 shadow-sm backdrop-blur-md transition-all duration-300">
      <%!-- Phones (under md): two rows, made by flex-wrap + order-* on ONE copy of each item,
           so the SearchBar and modals still render once. md and up: the single desktop row. --%>
      <div class="flex w-full flex-wrap items-center gap-x-1.5 gap-y-2 px-4 py-2 sm:px-6 md:h-16 md:flex-nowrap md:gap-4 md:py-0">

        <button
          type="button"
          phx-click="toggle_sidebar"
          phx-target={@myself}
          aria-label="Open menu"
          class="order-1 -ml-2 p-2 rounded-lg text-gray-700 hover:bg-gray-100 hover:text-orange-500 transition cursor-pointer md:order-none"
        >
          <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M4 6h16M4 12h16M4 18h16" />
          </svg>
        </button>

        <!-- Logo -->
        <.link navigate={~p"/"} class="order-2 text-2xl font-bold tracking-tight shrink-0 md:order-none md:mr-2">
          <.logo />
        </.link>

        <!-- Search: inline on desktop; on phones a full-width last row, toggled by the search icon -->
        <div class={[
          "order-10 basis-full md:order-none md:block md:flex-1 md:basis-auto md:max-w-xl",
          if(@mobile_search_open, do: "block", else: "hidden")
        ]}>
          <.live_component module={UdoWeb.SearchBar} id="search-bar" current_user_id={@current_user_id} />
        </div>

        <!-- Open App (phones only). The hook adds ?to=<this page> on tap and hides it after 3 taps. -->
        <div :if={@show_open_app} id="open-app" phx-hook="OpenApp" phx-update="ignore"
          class="order-3 ml-auto flex min-h-11 items-center md:hidden">
          <a href="/open-app" class="inline-flex h-9 items-center rounded-full bg-orange-500 px-4 text-sm font-bold text-white transition hover:bg-orange-600">
            Open App
          </a>
        </div>

        <!-- Thin line between row 1 and row 2 (phones only) -->
        <div class="order-4 -mx-4 h-px basis-[calc(100%+2rem)] bg-gray-200 sm:-mx-6 sm:basis-[calc(100%+3rem)] md:hidden" aria-hidden="true"></div>

        <!-- Delivery / Pickup toggle -->
        <div class="order-6 grid flex-shrink-0 cursor-pointer grid-cols-2 gap-0.5 rounded-full border border-gray-200 bg-gray-100 p-0.5 shadow-inner md:order-none">
          <button
            type="button"
            phx-click="set_delivery_mode"
            phx-target={@myself}
            phx-value-mode="delivery"
            class={[
              "cursor-pointer rounded-full px-2 py-1.5 text-center text-[11px] font-semibold transition-all duration-200 md:px-4 md:py-2 md:text-xs",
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
              "cursor-pointer rounded-full px-2 py-1.5 text-center text-[11px] font-semibold transition-all duration-200 md:px-4 md:py-2 md:text-xs",
              if(@delivery_mode == :pickup, do: "bg-white text-orange-600 shadow-sm", else: "text-gray-500 hover:text-gray-700")
            ]}
          >
            Pickup
          </button>
        </div>

        <!-- Delivery Address / Schedule (schedule lives in the side menu on phones) -->
        <div class="order-5 inline-flex h-10 min-w-0 flex-1 items-center rounded-full bg-gray-100 p-1 md:order-none md:min-w-[280px] md:flex-none md:flex-shrink-0">
          <button
            type="button"
            phx-click="open_address_modal"
            phx-target={@myself}
            title={assigns[:current_address] || assigns[:delivery_address]}
            class="flex min-w-0 flex-1 cursor-pointer items-center gap-1.5 rounded-full px-2 py-1.5 text-sm whitespace-nowrap transition-colors duration-150 ease-in-out hover:bg-white hover:shadow-sm md:flex-none md:flex-shrink-0 md:px-3"
          >
            <svg class="h-4 w-4 flex-shrink-0 text-gray-600" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17.657 16.657L13.414 20.9a1.998 1.998 0 01-2.827 0l-4.244-4.243a8 8 0 1111.314 0z" />
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 11a3 3 0 11-6 0 3 3 0 016 0z" />
            </svg>
            <span class="min-w-0 truncate text-gray-900 md:max-w-[140px] lg:max-w-[180px]">
              {short_address(assigns[:current_address] || assigns[:delivery_address]) || "Please input your address."}
            </span>
            <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
            </svg>
          </button>

          <span class="pointer-events-none my-1 hidden w-px flex-shrink-0 self-stretch bg-gray-300 md:block" aria-hidden="true"></span>

          <button
            type="button"
            phx-click="open_schedule"
            phx-target={@myself}
            class="hidden min-w-0 flex-shrink-0 cursor-pointer items-center gap-1 rounded-full px-3 py-1.5 text-sm font-semibold whitespace-nowrap text-orange-600 transition-colors duration-150 ease-in-out hover:bg-white hover:shadow-sm md:flex"
          >
            <span class="truncate">{assigns[:delivery_eta] || "Schedule Delivery"}</span>
            <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
            </svg>
          </button>
        </div>

        <!-- Search icon (phones only): shows/hides the search row -->
        <button type="button" phx-click="toggle_mobile_search" phx-target={@myself}
          aria-label="Search"
          class={[
            "order-7 flex h-9 w-9 flex-shrink-0 cursor-pointer items-center justify-center rounded-full transition md:hidden",
            if(@mobile_search_open, do: "bg-orange-50 text-orange-500", else: "text-gray-600 hover:bg-gray-100")
          ]}>
          <svg class="h-5 w-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M21 21l-4.35-4.35M17 11a6 6 0 11-12 0 6 6 0 0112 0z" />
          </svg>
        </button>

        <!-- For restaurants: wide screens only; narrower screens get it as the first item in the side menu -->
        <.link navigate={~p"/owner"}
          class="hidden flex-shrink-0 items-center rounded-full border border-gray-300 px-4 h-10 text-sm font-semibold text-gray-800 whitespace-nowrap transition hover:border-gray-500 cursor-pointer xl:inline-flex">
          For restaurants
        </.link>

        <!-- Cart -->
       <div class="order-8 flex items-center flex-shrink-0 md:order-none">
        <button type="button" phx-click="open_cart" phx-target={@myself}
          aria-label="Cart"
          class={[
            "flex items-center justify-center gap-1.5 rounded-full transition cursor-pointer h-9 md:h-10",
            @cart_count > 0 && "bg-orange-500 hover:bg-orange-600 text-white px-3 md:px-4",
            @cart_count == 0 && "text-gray-600 hover:bg-gray-100 hover:text-orange-500 w-9 md:w-10"
          ]}>
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.293 2.293c-.63.63-.184 1.707.707 1.707H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z" />
          </svg>
          <span :if={@cart_count > 0} class="text-sm font-bold leading-none">
            {@cart_count > 99 && "99+" || @cart_count}
          </span>
        </button>
      </div>

        <!-- Account (phones: just the round icon) -->
        <div class="order-9 relative flex-shrink-0 md:order-none">
          <%= if @current_user do %>
            <button type="button" phx-click="toggle_user_dropdown" phx-target={@myself}
              aria-label="Account"
              class="flex cursor-pointer items-center gap-2 rounded-full transition hover:bg-gray-100 md:border md:border-gray-200 md:px-2 md:py-1.5">


              <div class="flex h-8 w-8 items-center justify-center rounded-full bg-orange-500 text-xs font-semibold text-white md:h-7 md:w-7">
                {user_initials(@current_user)}
              </div>
              <span class="hidden md:inline text-sm font-semibold text-gray-900 max-w-[8rem] truncate">
                {display_name(@current_user)}
              </span>
              <svg class="hidden h-3 w-3 text-gray-500 md:block" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
              </svg>
            </button>

            <div :if={assigns[:show_user_dropdown]}
              class="absolute right-0 z-50 mt-2 w-56 overflow-hidden rounded-2xl border border-gray-200 bg-white shadow-2xl">
              <div class="border-b border-gray-100 px-4 py-3">
                <p class="text-sm font-semibold text-gray-900 truncate">{display_name(@current_user)}</p>
                <p class="text-xs text-gray-500 truncate">{@current_user.phone || shown_email(@current_user)}</p>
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
            <%!-- Phones: one person icon; the sign-in modal links to sign-up --%>
            <button type="button" phx-click="open_signin_modal" phx-target={@myself}
              aria-label="Sign in"
              class="flex h-9 w-9 cursor-pointer items-center justify-center rounded-full text-gray-600 transition hover:bg-gray-100 hover:text-orange-500 md:hidden">
              <svg class="h-6 w-6" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M5.121 17.804A9 9 0 0112 15a9 9 0 016.879 2.804M15 10a3 3 0 11-6 0 3 3 0 016 0zm6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
              </svg>
            </button>

            <div class="hidden items-center gap-2 md:flex">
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

    <!-- LEFT SIDEBAR (full height, with a backdrop and a close button) -->
    <div :if={@sidebar_open} class="fixed inset-0 z-[60] bg-black/40" phx-click="close_sidebar" phx-target={@myself} aria-hidden="true"></div>
    <div class={"fixed inset-y-0 left-0 z-[70] w-72 max-w-[85vw] overflow-y-auto bg-white shadow-xl transform transition-transform duration-200 ease-out " <> if(@sidebar_open, do: "translate-x-0", else: "-translate-x-full")}>
      <div class="flex items-center justify-between px-6 pt-4">
        <span class="text-2xl font-bold tracking-tight"><.logo /></span>
        <button type="button" phx-click="close_sidebar" phx-target={@myself} aria-label="Close menu"
          class="-mr-2 rounded-lg p-2 text-gray-700 transition hover:bg-gray-100 cursor-pointer">
          <svg class="h-6 w-6" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>
      </div>
      <div class="p-6 space-y-2">
        <.link navigate={~p"/owner"}
          class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition cursor-pointer xl:hidden">
          <span class="text-xl">🍽️</span><span>For restaurants</span>
        </.link>
        <button type="button" phx-click="open_schedule" phx-target={@myself}
          class="flex w-full items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-orange-600 font-semibold text-base transition cursor-pointer md:hidden">
          <span class="text-xl">🕒</span><span>{assigns[:delivery_eta] || "Schedule Delivery"}</span>
        </button>
        <%!-- Hidden for now: the site is restaurants only. Uncomment to bring them back.
        <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl bg-orange-50 text-orange-600 font-semibold text-base transition">
          <span class="text-xl">🏠</span><span>Home</span>
        </.link>
        <.link navigate={~p"/grocery"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🛒</span><span>Grocery</span>
        </.link>
        Retail and Convenience have no pages yet, so they go Home.
        <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🛍️</span><span>Retail</span>
        </.link>
        <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">⏱️</span><span>Convenience</span>
        </.link>
        Browse All has no page yet, so it goes Home.
        <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
          <span class="text-xl">🔍</span><span>Browse All</span>
        </.link>
        --%>
      </div>
    </div>

    <!-- SIGN IN MODAL start 192 & ends at 322  (unchanged logic, not shown here for brevity — keep exactly as-is) -->

    <.live_component module={UdoWeb.SigninModal} id="signin-modal" open={@show_signin_modal} />

    <.live_component module={UdoWeb.SignupModal} id="signup-modal" open={@show_signup_modal} />

    <.live_component module={UdoWeb.CartComponent} id="cart-sidebar" open={@cart_open} cart_count={@cart_count} current_user_id={@current_user && @current_user.id}
  active_brand_id={assigns[:active_brand_id]} item_modal_brand_id={assigns[:item_modal_brand_id]} />
    <.live_component module={UdoWeb.ScheduleModal} id="schedule-modal" open={@show_schedule_modal} />

    <.live_component
        module={UdoWeb.AddressModal}
        id="address-modal"
        open={@show_address_modal}
        saved_addresses={@saved_addresses}
        current_user_id={@current_user_id}
      />


  </div>
  """
end



defp first_name(user), do: profile_field(user, :first_name)
defp last_name(user), do: profile_field(user, :last_name)

defp profile_field(user, field) do
  case Map.get(user, :profile) do
    %{} = profile -> present(Map.get(profile, field))
    _ -> nil
  end
end

defp user_initials(user) do
  first = first_name(user)
  last = last_name(user)

  cond do
    first && last -> String.upcase(String.first(first) <> String.first(last))
    first -> String.upcase(String.first(first))
    email = shown_email(user) -> String.upcase(String.first(email))
    true -> "?"
  end
end

defp display_name(user) do
  first_name(user) || user.phone || shown_email(user) || "Account"
end

# Apple's "Hide My Email" relay addresses mean nothing to the user: don't show them.
defp shown_email(user) do
  case present(Map.get(user, :email)) do
    nil -> nil
    email -> if String.ends_with?(email, "@privaterelay.appleid.com"), do: nil, else: email
  end
end

defp present(nil), do: nil
defp present(str) when is_binary(str) do
  case String.trim(str) do
    "" -> nil
    trimmed -> trimmed
  end
end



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



  # SIGN IN end

# SCHEDULE MODAL START



  # @impl true
  # def handle_event("open_schedule_modal", _params, socket) do
  #   {:noreply, assign(socket, show_schedule_modal: true)}
  # end

  @impl true
    def handle_event("open_schedule", _, socket) do
      {:noreply, assign(socket, show_schedule_modal: true, sidebar_open: false)}
    end

# SCHEDULE MODAL END

# CART START
  @impl true
  def handle_event("open_cart", _params, socket) do
    {:noreply, assign(socket, :cart_open, true)}
  end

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

  @impl true
  def handle_event("toggle_mobile_search", _params, socket) do
    {:noreply, assign(socket, mobile_search_open: !socket.assigns.mobile_search_open)}
  end

# def update(assigns, socket): This is the mandatory callback function invoked whenever
# the parent view sends new data (assigns) down to this LiveComponent before it renders.


  @impl true
  def handle_event("open_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: true, address_query: "", address_suggestions: [])}
  end

  @impl true
  def handle_event("close_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: false, address_suggestions: [])}
  end

  @doc """
  The company name from /a/sitesettings, two-colored like the footer logo (`.bs-logo`):
  the first part in the brand orange, the rest gray. "FastCart" → "Fast" + "Cart"
  (split at the second capital letter), "A-B" → "A-" + "B". A name with neither is all gray.
  """
  attr :first_class, :string, default: "text-[#F47A2A]"
  attr :rest_class, :string, default: "text-gray-800"

  def logo(assigns) do
    {first, rest} = split_logo(Udo.SiteVariables.company_name())
    assigns = assign(assigns, first: first, rest: rest)

    ~H"""
    <span :if={@first != ""} class={@first_class}>{@first}</span><span class={@rest_class}>{@rest}</span>
    """
  end

  @street_words %{
    "street" => "St", "avenue" => "Ave", "road" => "Rd", "boulevard" => "Blvd",
    "drive" => "Dr", "place" => "Pl", "court" => "Ct", "lane" => "Ln", "terrace" => "Ter",
    "northeast" => "NE", "northwest" => "NW", "southeast" => "SE", "southwest" => "SW"
  }

  @doc """
  Short address for the header: the part before the first comma, with common street
  words shortened. "1010 Half Street Southeast, Washington, DC" → "1010 Half St SE".
  The placeholder "Please input your address." and nil pass through unchanged.
  """
  def short_address(nil), do: nil
  def short_address("Please input your address." = text), do: text

  def short_address(address) do
    address
    |> String.split(",", parts: 2)
    |> hd()
    |> String.split()
    |> Enum.map_join(" ", &Map.get(@street_words, String.downcase(&1), &1))
  end

  defp split_logo(name) do
    cond do
      String.contains?(name, "-") ->
        [first, rest] = String.split(name, "-", parts: 2)
        {first <> "-", rest}

      match = Regex.run(~r/^(.+?)(\p{Lu}.*)$/u, name, capture: :all_but_first) ->
        List.to_tuple(match)

      true ->
        {"", name}
    end
  end
end
