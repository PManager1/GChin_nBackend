defmodule UdoWeb.SettingsLive do
  use UdoWeb, :live_view

  # use UdoWeb.ScheduleModalHandler
  # use UdoWeb.AuthModalLive
  # use UdoWeb.SearchHandlers

  alias Udo.SettingsAPI

  on_mount {UdoWeb.UserAuth, :mount_current_user}


  # @impl true
  # def mount(_params, _session, socket) do
  #   {:ok, assign(socket, cart_count: 0, current_address: nil), layout: {UdoWeb.Layouts, :app}}
  # end




  @default_sections %{
    account: true,
    security: true,
    notifications: true,
    privacy: true,
    language: true
  }

  @default_profile %{
    first_name: "",
    last_name: "",
    email: "",
    phone_number: "",
    home_address: "",
    profile_image: "",
    is_verified: false,
    notifications: %{email: true, push: true, sms: false, marketing: true},
    privacy: %{profile_visibility: true, show_location: true, allow_messages: true},
    language: "en",
    currency: "usd",
    time_zone: "est"
  }

  @notification_items [
    %{
      key: "email",
      title: "Email Notifications",
      desc: "Receive updates about your bookings via email"
    },
    %{
      key: "push",
      title: "Push Notifications",
      desc: "Receive push notifications on your device"
    },
    %{
      key: "sms",
      title: "SMS Notifications",
      desc: "Receive text messages for important updates"
    },
    %{key: "marketing", title: "Marketing Emails", desc: "Receive special offers and promotions"}
  ]

  @privacy_items [
    %{
      key: "profile_visibility",
      title: "Profile Visibility",
      desc: "Make your profile visible to other users"
    },
    %{
      key: "show_location",
      title: "Show Location",
      desc: "Display your location on your profile"
    },
    %{key: "allow_messages", title: "Allow Messages", desc: "Let other users send you messages"}
  ]



  # @impl true
  # def mount(_params, session, socket) do
  #   current_user = socket.assigns[:current_user]
  #   # Check both atom and string keys for the user session token
  #   user_token = session["user_token"] || session[:user_token] || ""




  @impl true
  def mount(_params, session, socket) do
    current_user = socket.assigns[:current_user]
    user_token = session["user_token"] || session[:user_token] || ""

    # Fetch profile data safely depending on what's available
    # profile =
    #   cond do
    #     current_user && Map.get(current_user, :id) -> SettingsAPI.fetch_profile(current_user[:id])
    #     current_user && Map.get(current_user, "id") -> SettingsAPI.fetch_profile(current_user["id"])
    #     user_token != "" -> SettingsAPI.fetch_profile(user_token)
    #     true -> @default_profile
    #   end

    profile =
      if current_user && current_user.id do
        SettingsAPI.fetch_profile(current_user.id)
      else
        @default_profile
      end


  IO.inspect(session, label: "RAW SESSION IN SETTINGS MOUNT")



  # @impl true
  # def mount(_params, session, socket) do
  #   current_user = socket.assigns[:current_user]
  #   user_token = Map.get(session, "user_token", "")


  # @impl true
  # def mount(_params, session, socket) do
  #   current_user = socket.assigns[:current_user]
  #   # Fallback to check if token is nested in session or current_user
  #   user_token = Map.get(session, "user_token") || socket.assigns[:user_token] || get_in(current_user || %{}, [:token])


     # Availability data
    # available_dates = AvailabilityAPI.list_available_dates()

    # available_slots_by_date =
    #   Enum.into(available_dates, %{}, fn date ->
    #     {Date.to_string(date), AvailabilityAPI.get_slots_for_date(date)}
    #   end)



    socket =
      socket
      |> assign(:current_user, current_user)
      |> assign(:user_token, user_token)
      |> assign(:profile, @default_profile)
      |> assign(:sections, @default_sections)
      |> assign(:delete_confirm, "")
      |> assign(:delete_modal_open, false)
      |> assign(:profile_loading, true)
      |> assign(:not_logged_in, false)
      |> assign(:toast, %{show: false, message: "", type: "success"})
      |> assign(:notification_items, @notification_items)
      |> assign(:privacy_items, @privacy_items)
      # |> assign(:cart, hydrate_cart(socket.assigns[:current_user]))
      # |> assign(:cart_open, false)
      |> assign(:sidebar_open, false)
      |> assign(:notification_count, 0)
      |> assign(:delivery_mode, "delivery")
      |> assign(:delivery_address, "Please input your address.")
      |> assign(:delivery_eta, "Delivery by Today 3:00 PM")
      |> assign(:mobile_search_open, false)
      |> assign(:user_dropdown_open, false)
      |> assign(:address_modal_open, false)
      |> assign(:schedule_modal_open, false)
      |> assign(:schedule_notice, "")
      |> assign(:selected_date, nil)
      |> assign(:selected_slot, nil)
      |> assign(:search_query, "")
      # |> assign(:available_dates, available_dates)
      # |> assign(:available_slots_by_date, available_slots_by_date)
      |> assign(:available_slots, [])

    if user_token != "" && current_user do
      {:ok, load_data(socket)}
    else
      socket = assign(socket, :profile_loading, false)
      {:ok, socket}
    end
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("toggle_section", %{"section" => section}, socket) do
    current = Map.get(socket.assigns.sections, section, true)
    {:noreply, assign(socket, :sections, Map.put(socket.assigns.sections, section, not current))}
  end

  # def handle_event("save_account", params, socket) do
  #   attrs =
  #     Map.merge(socket.assigns.profile, %{
  #       first_name: Map.get(params, "first_name", ""),
  #       last_name: Map.get(params, "last_name", ""),
  #       email: Map.get(params, "email", ""),
  #       phone_number: clean_phone(Map.get(params, "phone_number", "")),
  #       home_address: Map.get(params, "home_address", "")
  #     })

  #   case SettingsAPI.save_profile(socket.assigns.user_token, attrs) do
  #     {:ok, profile} ->
  #       socket =
  #         socket
  #         |> assign(:profile, Map.merge(socket.assigns.profile, profile))
  #         |> toast_notification("Profile updated successfully!")

  #       {:noreply, socket}

  #     {:error, msg} ->
  #       socket = toast_notification(socket, msg, "error")
  #       {:noreply, socket}
  #   end
  # end

  @impl true
  def handle_event("save_account", params, socket) do
    user_id = socket.assigns.current_user && socket.assigns.current_user.id
    current_profile = socket.assigns[:profile] || @default_profile

    case user_id do
      nil ->
        {:noreply, put_flash(socket, :error, "You must be logged in.") |> push_navigate(to: "/")}

      _id ->
        attrs =
          Map.merge(current_profile, %{
            first_name: Map.get(params, "first_name", ""),
            last_name: Map.get(params, "last_name", ""),
            email: Map.get(params, "email", ""),
            phone_number: Map.get(params, "phone_number", ""),
            home_address: Map.get(params, "home_address", "")
          })

        case SettingsAPI.save_profile(user_id, attrs) do
          {:ok, profile} ->
            socket =
              socket
              |> assign(:profile, profile)
              |> toast_notification("Profile updated successfully!")

            {:noreply, socket}

          {:error, msg} ->
            {:noreply, toast_notification(socket, msg, "error")}
        end
    end
  end



  def handle_event("save_security", _params, socket) do
    socket
    |> toast_notification("Password change will be available soon.")
  end

  def handle_event("save_notifications", params, socket) do
    notifs =
      params
      |> Map.take(["email", "push", "sms", "marketing"])
      |> Map.new(fn {k, v} -> {k, v == "true"} end)

    profile_params = Map.put(socket.assigns.profile, "notifications", notifs)

    case SettingsAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Settings saved successfully!")
        {:noreply, socket}

      {:error, msg} ->
        socket = toast_notification(socket, msg, "error")
        {:noreply, socket}
    end
  end

  def handle_event("save_privacy", params, socket) do
    privacy =
      params
      |> Map.take(["profile_visibility", "show_location", "allow_messages"])
      |> Map.new(fn {k, v} -> {k, v == "true"} end)

    profile_params = Map.put(socket.assigns.profile, "privacy", privacy)

    case SettingsAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Settings saved successfully!")
        {:noreply, socket}

      {:error, msg} ->
        socket = toast_notification(socket, msg, "error")
        {:noreply, socket}
    end
  end

  def handle_event("save_language", params, socket) do
    lang_attrs = %{
      language: Map.get(params, "language", "en"),
      currency: Map.get(params, "currency", "usd"),
      time_zone: Map.get(params, "time_zone", "est")
    }

    profile_params =
      socket.assigns.profile
      |> Map.put("language", Map.get(lang_attrs, :language))
      |> Map.put("currency", Map.get(lang_attrs, :currency))
      |> Map.put("time_zone", Map.get(lang_attrs, :time_zone))

    case SettingsAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Settings saved successfully!")
        {:noreply, socket}

      {:error, msg} ->
        socket = toast_notification(socket, msg, "error")
        {:noreply, socket}
    end
  end

  def handle_event("open_delete_modal", _, socket) do
    {:noreply, assign(socket, :delete_modal_open, true)}
  end

  def handle_event("close_delete_modal", _, socket) do
    {:noreply, assign(socket, :delete_modal_open, false) |> assign(:delete_confirm, "")}
  end

  def handle_event("confirm_delete", _, socket) do
    if socket.assigns.delete_confirm == "DELETE" do
      case SettingsAPI.delete_account(socket.assigns.user_token) do
        {:ok, msg} ->
          socket =
            socket
            |> assign(:delete_modal_open, false)
            |> assign(:delete_confirm, "")
            |> toast_notification(msg)

          {:noreply, push_navigate(socket, to: ~p"/auth/logout")}

        {:error, msg} ->
          socket =
            socket
            |> assign(:delete_modal_open, false)
            |> assign(:delete_confirm, "")
            |> toast_notification(msg, "error")

          {:noreply, socket}
      end
    else
      {:noreply,
       toast_notification(socket, "Please type \"DELETE\" to confirm account deletion.", "error")}
    end
  end

  def handle_event("keydown_delete", %{"key" => "Escape"}, socket) do
    {:noreply, assign(socket, :delete_modal_open, false)}
  end

  def handle_event("toggle_cart", _, socket) do
    {:noreply, assign(socket, :cart_open, not socket.assigns.cart_open)}
  end

  def handle_event("toggle_sidebar", _, socket) do
    {:noreply, assign(socket, :sidebar_open, not socket.assigns.sidebar_open)}
  end

  def handle_event("toggle_mobile_search", _, socket) do
    {:noreply, assign(socket, :mobile_search_open, not socket.assigns.mobile_search_open)}
  end

  def handle_event("toggle_user_dropdown", _, socket) do
    {:noreply, assign(socket, :user_dropdown_open, not socket.assigns.user_dropdown_open)}
  end

  def handle_event("open_address_modal", _, socket) do
    {:noreply, assign(socket, :address_modal_open, true)}
  end

  def handle_event("close_address_modal", _, socket) do
    {:noreply, assign(socket, :address_modal_open, false)}
  end

  def handle_event("close_sidebar", _, socket) do
    {:noreply, assign(socket, :sidebar_open, false)}
  end

  def handle_event("close_cart", _, socket) do
    {:noreply, assign(socket, :cart_open, false)}
  end

  def handle_event("close_mobile_search", _, socket) do
    {:noreply, assign(socket, :mobile_search_open, false)}
  end

  def handle_event("close_user_dropdown", _, socket) do
    {:noreply, assign(socket, :user_dropdown_open, false)}
  end

@impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50 py-8">
      <div class="max-w-4xl mx-auto px-4 sm:px-6 lg:px-8">
        <div class="mb-8">
          <h1 class="text-3xl font-bold text-gray-900 mb-2">Settings</h1>
          <p class="text-gray-600">Manage your account settings and preferences</p>
        </div>

        <!-- Optional Debug View: Remove once verified -->
        <pre class="bg-gray-800 text-green-400 p-4 mb-8 rounded text-xs overflow-auto">
          <%= inspect(@profile, pretty: true) %>
        </pre>

        <div class="space-y-6">
          <!-- Account Information Card -->
          <div class="bg-white rounded-2xl shadow-sm border border-gray-200 p-6">
            <h2 class="text-xl font-bold text-gray-900 mb-4">Account Information</h2>

            <form phx-submit="save_account" class="space-y-4">
              <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div>
                  <label class="block text-sm font-medium text-gray-700 mb-2">First Name</label>
                  <input
                    type="text"
                    name="first_name"
                    value={@profile[:first_name] || @profile["first_name"] || ""}
                    class="w-full px-4 py-3 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500"
                  />
                </div>
                <div>
                  <label class="block text-sm font-medium text-gray-700 mb-2">Last Name</label>
                  <input
                    type="text"
                    name="last_name"
                    value={@profile[:last_name] || @profile["last_name"] || ""}
                    class="w-full px-4 py-3 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500"
                  />
                </div>
              </div>

              <div>
                <label class="block text-sm font-medium text-gray-700 mb-2">Email Address</label>
                <input
                  type="email"
                  name="email"
                  value={@profile[:email] || @profile["email"] || ""}
                  class="w-full px-4 py-3 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500"
                />
              </div>

              <div>
                <label class="block text-sm font-medium text-gray-700 mb-2">Phone Number</label>
                <input
                  type="tel"
                  name="phone_number"
                  value={@profile[:phone_number] || @profile["phone_number"] || ""}
                  class="w-full px-4 py-3 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500"
                />
              </div>

              <button
                type="submit"
                class="bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3 px-6 rounded-lg transition-colors"
              >
                Save Changes
              </button>
            </form>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # -- Internal helpers --

  # defp load_data(socket) do
  #   user_token = socket.assigns.user_token

  #   profile =
  #     case SettingsAPI.fetch_profile(user_token) do
  #       {:ok, p} -> p
  #     end

  #   socket
  #   |> assign(:profile, profile)
  #   |> assign(:profile_loading, false)
  # end

  defp load_data(socket) do
    user_id = socket.assigns.current_user && socket.assigns.current_user.id

    profile =
      if user_id do
        SettingsAPI.fetch_profile(user_id) || @default_profile
      else
        @default_profile
      end

    socket
    |> assign(:profile, profile)
    |> assign(:profile_loading, false)
  end

  defp toast_notification(socket, message, kind \\ "success") do
    kind_atom =
      case kind do
        "error" -> :error
        _ -> :info
      end

    socket
    |> assign(socket.assigns.flash |> Map.put(kind_atom, message))
    |> push_event("phx:toast", %{message: message, type: kind})
  end

  defp clean_phone(raw) do
    digits = String.replace(raw, ~r/\D/, "")
    last10 = String.slice(digits, -10, 10)
    "+1#{last10}"
  end

  defp format_phone_display(raw) do
    if raw == "" do
      ""
    else
      digits = String.replace(raw, ~r/\D/, "")
      last10 = String.slice(digits, -10, 10)
      "+1#{last10}"
    end
  end

  defp hydrate_cart(nil), do: Cart.empty_cart()

  defp hydrate_cart(current_user) do
    user_id = current_user[:id] || current_user["id"]
    cart = Cart.empty_cart()
    db_items = CartAPI.fetch_cart_items(user_id, cart.store_id)
    hydrated_items = Enum.map(db_items, &Cart.from_api_item/1)
    %{cart | items: hydrated_items}
  end

  def handle_info({:address_selected, address}, socket) do
    {:noreply,
     socket
     |> assign(:delivery_address, address)
     |> assign(:address_modal_open, false)}
  end

  def handle_info({:address_modal_closed}, socket) do
    {:noreply, assign(socket, :address_modal_open, false)}
  end

  def handle_info(_message, socket) do
    {:noreply, socket}
  end
end
