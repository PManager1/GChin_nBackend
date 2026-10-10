defmodule UdoWeb.ProfileLive do
  use UdoWeb, :live_view

  # use UdoWeb.ScheduleModalHandler
  # use UdoWeb.AuthModalLive
  # use UdoWeb.SearchHandlers

  alias Udo.ProfileAPI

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




  @impl true
  def mount(_params, session, socket) do
    current_user = socket.assigns[:current_user]
    user_token = session["user_token"] || session[:user_token] || ""


    profile =
      if current_user && current_user.id do
        ProfileAPI.fetch_profile(current_user.id)
      else
        @default_profile
      end


  IO.inspect(session, label: "RAW SESSION IN Profile MOUNT")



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
      # {:ok, load_data(socket)}
      {:ok, load_data(socket), layout: {UdoWeb.Layouts, :app}}
    else
      socket = assign(socket, :profile_loading, false)
      # {:ok, socket}
      {:ok, socket, layout: {UdoWeb.Layouts, :app}}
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



  @impl true
  def handle_event("save_account", params, socket) do
    user_id = socket.assigns.current_user && socket.assigns.current_user.id
    current_profile = socket.assigns[:profile] || @default_profile

    case user_id do
      nil ->
        {:noreply, put_flash(socket, :error, "You must be logged in.") |> push_navigate(to: "/")}

      _id ->
        profile_attrs =
          current_profile
          |> Map.drop([:phone_number, "phone_number"])
          |> Map.merge(%{
            first_name: Map.get(params, "first_name", ""),
            last_name: Map.get(params, "last_name", ""),
            email: Map.get(params, "email", ""),
            home_address: Map.get(params, "home_address", "")
          })

        phone_number = Map.get(params, "phone_number")

        with {:ok, profile} <- ProfileAPI.save_profile(user_id, profile_attrs),
              {:ok, phone_result} <- maybe_save_phone(user_id, phone_number) do
            socket =
              socket
              |> assign(:profile, profile)
              |> merge_updated_user(phone_result)
              |> toast_notification("Profile updated successfully!")

            {:noreply, socket}
          else
            {:error, msg} ->
              {:noreply, toast_notification(socket, msg, "error")}
          end
    end
  end

  defp maybe_save_phone(_user_id, nil), do: {:ok, :skipped}
  defp maybe_save_phone(_user_id, ""), do: {:ok, :skipped}

  defp maybe_save_phone(user_id, phone_number) do
    user = Udo.Accounts.get_user!(user_id)

    case Udo.Accounts.update_user(user, %{phone: phone_number}) do
      {:ok, updated_user} -> {:ok, updated_user}
      # FIX (warning): changeset is unused, rename to _changeset.
      {:error, changeset} -> {:error, "Could not update phone number."}
    end
  end


  defp merge_updated_user(socket, :skipped), do: socket
  # defp merge_updated_user(socket, %Udo.Accounts.User{} = user), do: assign(socket, :current_user, user)

  defp merge_updated_user(socket, %Udo.Accounts.User{} = user),
  do: assign(socket, :current_user, Udo.Repo.preload(user, :profile, force: true))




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

    case ProfileAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Profile saved successfully!")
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

    case ProfileAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Profile saved successfully!")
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

    case ProfileAPI.save_profile(socket.assigns.user_token, profile_params) do
      {:ok, profile} ->
        socket = assign(socket, :profile, Map.merge(socket.assigns.profile, profile))
        socket = toast_notification(socket, "Profile saved successfully!")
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
      case ProfileAPI.delete_account(socket.assigns.user_token) do
        {:ok, msg} ->
          socket =
            socket
            |> assign(:delete_modal_open, false)
            |> assign(:delete_confirm, "")
            |> toast_notification(msg)

          # FIX (real bug): /auth/logout has no route. Use redirect(socket, to: ~p"/") (web logout is DELETE /session, a LiveView can't navigate to it).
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
    <div class="min-h-screen bg-gray-50 py-2">
      <div class="max-w-7xl mx-auto sm:px-6 lg:px-8">
        <div class="mb-8">
          <h1 class="text-2xl sm:text-3xl font-bold text-gray-900 mb-2">Profile</h1>
          <p class="text-gray-600">Manage your account Profile and preferences</p>
        </div>

        <!-- Optional Debug View: Remove once verified
        # <pre class="bg-gray-800 text-green-400 p-4 mb-8 rounded text-xs overflow-auto">
        #   <%= inspect(@profile, pretty: true) %>
        # </pre> -->

        <div class="space-y-6">
          <!-- Account Information Card -->
            <div class="grid grid-cols-1 lg:grid-cols-12 gap-8">
          <!-- Left Sidebar Profile Card with Profile Image -->
          <div class="lg:col-span-4">
            <div class="bg-white rounded-2xl shadow-sm border border-gray-200 overflow-hidden">
              <!-- Top Banner Header -->
              <div class="h-20 bg-gradient-to-r from-orange-500 to-amber-500 relative"></div>

              <div class="px-6 pb-6 pt-0 relative">
                <!-- Profile Image Avatar Container -->
                <div class="flex justify-center">
                  <div class="-mt-10 mb-4 relative group">
                    <%= if avatar_url = (@profile[:avatar_url] || @profile["avatar_url"]) do %>
                      <img
                        src={avatar_url}
                        alt="Profile Image"
                        class="w-24 h-24 rounded-full border-4 border-white object-cover shadow-md bg-white"
                      />
                    <% else %>
                      <div class="w-24 h-24 rounded-full border-4 border-white bg-orange-100 flex items-center justify-center text-orange-600 shadow-md">
                        <svg class="w-14 h-14" fill="currentColor" viewBox="0 0 24 24">
                          <path d="M12 12c2.21 0 4-1.79 4-4s-1.79-4-4-4-4 1.79-4 4 1.79 4 4 4zm0 2c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z"/>
                        </svg>
                      </div>
                    <% end %>

                    <label class="absolute inset-0 rounded-full bg-black/40 flex items-center justify-center text-white opacity-0 group-hover:opacity-100 pointer-coarse:opacity-100 transition-opacity cursor-pointer text-xs font-medium">
                      <span>Change Photo</span>
                      <input type="file" name="avatar" class="hidden" phx-change="upload_avatar" />
                    </label>
                  </div>
                </div>

                <!-- User Metadata -->
                <div class="text-center mb-6">
                  <h3 class="text-xl font-bold text-gray-900">
                    <%= " #{@profile[:first_name] || @profile["first_name"] || ""} #{@profile[:last_name] || @profile["last_name"] || ""} " |> String.trim() |> case do "" -> "User"; name -> name end %>
                  </h3>
                  <p class="text-sm text-gray-500 mt-1">
                    <%= format_phone_display(@profile[:phone_number] || @profile["phone_number"] || "") %>
                  </p>
                </div>

                <!-- Metrics / Stats Row -->
                <div class="grid grid-cols-2 gap-4 py-4 border-t border-b border-gray-100 mb-6 text-center">
                  <div>
                    <span class="block text-lg font-bold text-gray-900"><%= @profile[:reviews_count] || @profile["reviews_count"] || 0 %></span>
                    <span class="block text-xs font-medium text-gray-500 uppercase tracking-wider">Reviews</span>
                  </div>
                  <div>
                    <span class="block text-lg font-bold text-gray-900"><%= @profile[:verification_status] || @profile["verification_status"] || "Verified" %></span>
                    <span class="block text-xs font-medium text-gray-500 uppercase tracking-wider">Status</span>
                  </div>
                </div>

                <!-- Log out Action Button -->
                <button
                  type="button"
                  phx-click="logout"
                  class="w-full bg-red-50 hover:bg-red-100 text-red-600 font-semibold py-3 px-4 rounded-xl transition-colors flex items-center justify-center space-x-2"
                >
                  <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17 16l4-4m0 0l-4-4m4 4H7m6 4v1a3 3 0 01-3 3H6a3 3 0 01-3-3V7a3 3 0 013-3h4a3 3 0 013 3v1"/>
                  </svg>
                  <span>Log out</span>
                </button>
              </div>
            </div>
          </div>

          <!-- Right Column Content (Your original Account Information Form) -->
          <div class="lg:col-span-8 space-y-6">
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
                  value={@current_user && @current_user.phone || ""}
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
      </div>
    </div>
    """
  end

  # -- Internal helpers --

  # defp load_data(socket) do
  #   user_token = socket.assigns.user_token

  #   profile =
  #     case ProfileAPI.fetch_profile(user_token) do
  #       {:ok, p} -> p
  #     end

  #   socket
  #   |> assign(:profile, profile)
  #   |> assign(:profile_loading, false)
  # end




  # defp load_data(socket) do
  #   user_id = socket.assigns.current_user && socket.assigns.current_user.id

  #   profile =
  #     if user_id do
  #       ProfileAPI.fetch_profile(user_id) || @default_profile
  #     else
  #       @default_profile
  #     end

  #   socket
  #   |> assign(:profile, profile)
  #   |> assign(:profile_loading, false)
  # end

  # 1. Step 1 (Keep this in load_data/1)
  defp load_data(socket) do
    user_id = socket.assigns.current_user && socket.assigns.current_user.id
    profile =
      if user_id do
        ProfileAPI.fetch_profile(user_id) || @default_profile
      else
        @default_profile
      end

    # Inject the phone directly from current_user
    profile = Map.put(profile, :phone_number, (socket.assigns.current_user && socket.assigns.current_user.phone) || "")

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

  # FIX (dead code): clean_phone/1 is never used. Delete it.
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

  # FIX (dead code): hydrate_cart/1 is unused and calls missing Cart/CartAPI modules. Delete both clauses.
  defp hydrate_cart(nil), do: Cart.empty_cart()

  defp hydrate_cart(current_user) do
    user_id = current_user[:id] || current_user["id"]
    cart = Cart.empty_cart()
    db_items = CartAPI.fetch_cart_items(user_id, cart.store_id)
    hydrated_items = Enum.map(db_items, &Cart.from_api_item/1)
    %{cart | items: hydrated_items}
  end

  # FIX (warning): add @impl true above handle_info.
  def handle_info({:address_selected, address}, socket) do
    {:noreply,
     socket
     |> assign(:delivery_address, address)
     |> assign(:address_modal_open, false)}
  end


  def handle_info(_message, socket) do
    {:noreply, socket}
  end
end
