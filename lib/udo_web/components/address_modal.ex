defmodule UdoWeb.AddressModal do
  @moduledoc """
  Select Address modal: search (Google Places), saved addresses, then type and
  details steps.

  Every picked address is checked against the active service polygons. Outside
  the area (or while service is paused) the search body swaps inline to a
  "not here yet" panel that adds the user to the waitlist (Udo.ZoneInterests).
  The server re-checks on save, so this is UX, not the enforcement.
  """
  use UdoWeb, :live_component

  alias Phoenix.LiveView.JS
  alias Udo.{Addresses, Geocoding, ZoneInterests}
  alias Udo.ServiceArea.Copy

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if just_opened?(socket) do
          user_id = assigns[:current_user_id]

          saved_addresses =
            case user_id do
              nil -> []
              id -> Udo.Addresses.list_user_addresses(id)
            end

          contact =
            case user_id && Udo.Repo.get(Udo.Accounts.User, user_id) do
              nil -> nil
              user -> ZoneInterests.default_contact(user)
            end

        assign(socket,
          step: :select,
          query: "",
          suggestions: [],
          places_session: Ecto.UUID.generate(),
          select_error: nil,
          zone_state: nil,
          zone_info: nil,
          contact: contact,
          contact_on_file: contact,
          editing_contact: is_nil(contact),
          contact_valid?: Udo.ZoneInterest.valid_contact?(contact),
          contact_error: nil,
          pending_meta: nil,
          # saved_addresses: assigns[:saved_addresses] || [],
          saved_addresses: saved_addresses,
          pending_address: nil,
          selected_type: "house",
          delivery_preference: "leave_at_door",
          delivery_instructions: "",
          personal_label: "none",
          custom_label: "",
          is_gifting: false,
          unit_number: "",
          current_user_id: assigns[:current_user_id],
          save_error: nil,
          initialized: true
        )
      else
        socket
        |> assign_new(:step, fn -> :select end)
        |> assign_new(:query, fn -> "" end)
        |> assign_new(:suggestions, fn -> [] end)
        |> assign_new(:saved_addresses, fn -> [] end)
        |> assign_new(:pending_address, fn -> nil end)
        |> assign_new(:selected_type, fn -> "house" end)
        |> assign_new(:delivery_preference, fn -> "leave_at_door" end)
        |> assign_new(:delivery_instructions, fn -> "" end)
        |> assign_new(:personal_label, fn -> "none" end)
        |> assign_new(:custom_label, fn -> "" end)
        |> assign_new(:is_gifting, fn -> false end)
        |> assign_new(:unit_number, fn -> "" end)
        |> assign_new(:current_user_id, fn -> assigns[:current_user_id] end)
        |> assign_new(:save_error, fn -> nil end)
        |> assign_new(:places_session, fn -> Ecto.UUID.generate() end)
        |> assign_new(:select_error, fn -> nil end)
        |> assign_new(:zone_state, fn -> nil end)
        |> assign_new(:zone_info, fn -> nil end)
        |> assign_new(:contact, fn -> nil end)
        |> assign_new(:contact_on_file, fn -> nil end)
        |> assign_new(:editing_contact, fn -> true end)
        |> assign_new(:contact_valid?, fn -> false end)
        |> assign_new(:contact_error, fn -> nil end)
        |> assign_new(:pending_meta, fn -> nil end)
        |> assign_new(:initialized, fn -> false end)
      end

    # Closing resets, so the next open starts fresh (search view, reloaded addresses).
    socket = if socket.assigns[:open] == false, do: assign(socket, initialized: false), else: socket

    {:ok, socket}
  end

  defp just_opened?(socket) do
    Map.get(socket.assigns, :open, false) == true and
      Map.get(socket.assigns, :initialized, false) == false
  end

  # ---------- render ----------

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.select_step :if={@open and @step == :select} {assigns} />
      <.type_step :if={@open and @step == :type} {assigns} />
      <.details_step :if={@open and @step == :details} {assigns} />
    </div>
    """
  end

  # ---- Step 1: Select ----

  defp select_step(assigns) do
    ~H"""
    <div class="fixed inset-0 z-[100] flex items-center justify-center p-4"
         phx-window-keydown="close" phx-key="escape" phx-target={@myself}>
      <div class="absolute inset-0 bg-black/50" phx-click="close" phx-target={@myself}></div>
      <div class="relative w-full max-w-md bg-white rounded-2xl shadow-2xl overflow-hidden flex flex-col max-h-[85dvh]">
        <div class="flex items-center justify-between px-5 py-3 border-b border-gray-100 flex-shrink-0">
          <h3 class="text-lg font-bold text-gray-900">Select Address</h3>
          <button phx-click="close" phx-target={@myself} class="w-8 h-8 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 cursor-pointer">&times;</button>
        </div>

        <.zone_panel :if={@zone_state} {assigns} />

        <div :if={is_nil(@zone_state)} class="p-5 flex-1 overflow-y-auto">
          <%!-- phx-change on a form (not phx-keyup) so arrows/Shift/Tab don't fire; debounced 400ms --%>
          <form id="address-search-form" phx-change="search_query" phx-submit="noop" phx-target={@myself} class="relative" role="search">
            <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-500 pointer-events-none" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" /></svg>
            <input type="text" name="query" value={@query} phx-debounce="400"
              placeholder="Search or enter a new address..." autocomplete="off" autofocus aria-label="Search for an address"
              class="w-full bg-[#F3F4F6] border-none rounded-full pl-9 pr-8 py-2.5 text-sm text-gray-900 focus:outline-none focus:ring-2 focus:ring-orange-400" />
            <button :if={@query != ""} type="button" phx-click="clear_query" phx-target={@myself} aria-label="Clear search" class="absolute right-3 top-1/2 -translate-y-1/2 text-gray-900 cursor-pointer">&times;</button>
          </form>

          <p :if={@select_error} class="mt-2 text-sm text-red-600" role="alert">{@select_error}</p>

          <div :if={@suggestions != []} class="mt-1 max-h-48 overflow-y-auto">
            <button :for={s <- @suggestions} type="button" phx-click="add_new_address"
              phx-value-address={s.description} phx-value-place_id={s.place_id} phx-target={@myself}
              class="w-full text-left px-3 py-2 text-sm text-gray-900 hover:bg-orange-50 rounded-lg flex items-center gap-2 cursor-pointer [&.phx-click-loading]:bg-orange-50 [&.phx-click-loading]:pointer-events-none">
              <svg class="w-4 h-4 text-gray-900 flex-shrink-0 [.phx-click-loading_&]:hidden" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M17.657 16.657L13.414 20.9a1.998 1.998 0 01-2.827 0l-4.244-4.243a8 8 0 1111.314 0z" /><path stroke-linecap="round" stroke-linejoin="round" d="M15 11a3 3 0 11-6 0 3 3 0 016 0z" /></svg>
              <span class="hidden [.phx-click-loading_&]:inline-block w-4 h-4 flex-shrink-0 rounded-full border-2 border-orange-200 border-t-orange-500 animate-spin" aria-hidden="true"></span>
              <span>{s.description}</span>
            </button>
          </div>

          <p class="text-md font-bold text-black mt-6 mb-2">Saved addresses</p>

          <p :if={@saved_addresses == []} class="text-sm text-gray-900">No saved addresses yet.</p>

          <div :if={@saved_addresses != []} class="max-h-64 overflow-y-auto">
            <div :for={a <- @saved_addresses} class="flex items-center gap-2 py-3 border-b border-gray-100">

              <button type="button" phx-click="select_saved_address" phx-value-id={a.id} phx-target={@myself}
                  class="flex-1 min-w-0 text-left text-sm text-black hover:text-orange-600 cursor-pointer">

                <span class="flex items-start gap-2">
                  <svg class="w-4 h-4 text-black fill-current flex-shrink-0 mt-0.5" viewBox="0 0 24 24"><path d="M12 2a8 8 0 00-8 8c0 5.4 7 11.5 7.3 11.8a1 1 0 001.4 0C13 21.5 20 15.4 20 10a8 8 0 00-8-8zm0 11a3 3 0 110-6 3 3 0 010 6z" /></svg>
                  <span class="min-w-0">
                    <span :if={a.address_type not in [nil, ""]} class="text-[10px] font-semibold uppercase tracking-wide bg-orange-100 text-orange-700 px-1.5 py-0.5 rounded-full mr-1.5 align-middle">{a.address_type}</span>
                    <span class="block text-sm font-semibold text-black break-words">{a.display}</span>
                    <span :if={a.is_default} class="block text-xs text-orange-600 font-medium">Default</span>
                  </span>
                </span>
              </button>
              <button type="button" phx-click="edit_address" phx-value-id={a.id} phx-target={@myself} class="p-1.5 text-gray-400 hover:text-gray-700" title="Edit">
                <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" /></svg>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # ---- Out-of-zone / paused panel (replaces the search body inline) ----

  defp zone_panel(assigns) do
    city = assigns.zone_info && assigns.zone_info[:city]

    {heading, body} =
      case assigns.zone_state do
        :out_of_zone -> {Copy.out_of_zone_message(city), Copy.out_of_zone_body()}
        :paused -> {Copy.paused_heading(), Copy.paused_message()}
        :joined -> {"You're on the list", Copy.joined_message()}
        :already -> {Copy.already_message(city), "We'll let you know as soon as we launch near you."}
      end

    assigns = assign(assigns, heading: heading, body: body, asking?: assigns.zone_state in [:out_of_zone, :paused])

    ~H"""
    <div
      id={"zone-panel-#{@zone_state}"}
      class="p-6 flex-1 overflow-y-auto flex flex-col items-center text-center"
      aria-live="polite"
      phx-mounted={
        JS.transition({"ease-out duration-200", "opacity-0 translate-y-2", "opacity-100 translate-y-0"}, time: 200)
        |> JS.focus(to: "#zone-heading")
      }
    >
      <div class={[
        "w-14 h-14 rounded-full flex items-center justify-center mb-4",
        @zone_state == :joined && "bg-green-100 text-green-600" || "bg-orange-100 text-orange-500"
      ]}>
        <svg :if={@zone_state != :joined} class="w-7 h-7" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 2a8 8 0 00-8 8c0 5.4 7 11.5 7.3 11.8a1 1 0 001.4 0C13 21.5 20 15.4 20 10a8 8 0 00-8-8zm0 11a3 3 0 110-6 3 3 0 010 6z" /></svg>
        <svg :if={@zone_state == :joined} class="w-7 h-7" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2.5" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" /></svg>
      </div>

      <h2 id="zone-heading" tabindex="-1" class="text-xl font-bold text-gray-900 focus:outline-none">{@heading}</h2>
      <p class="mt-2 text-sm text-gray-600 max-w-xs">{@body}</p>
      <p :if={@zone_info && @zone_info[:address]} class="mt-3 text-xs text-gray-500 max-w-xs break-words">{@zone_info[:address]}</p>

      <%!-- Ask for a contact (out of zone / paused) --%>
      <div :if={@asking? and @current_user_id} class="w-full mt-6">
        <form id="zone-contact-form" phx-change="validate_contact" phx-submit="notify_me" phx-target={@myself} class="w-full">
          <p :if={not @editing_contact} class="text-sm text-gray-700">
            We'll notify you at <span class="font-semibold text-gray-900 break-all">{@contact}</span>
            <button type="button" phx-click="change_contact" phx-target={@myself} class="ml-1 text-orange-600 font-semibold hover:text-orange-700 underline-offset-2 hover:underline">
              Change
            </button>
          </p>

          <div :if={@editing_contact}>
            <label for="zone-contact" class="sr-only">Email or phone number</label>
            <input id="zone-contact" type="text" name="contact" value={@contact} phx-debounce="200"
              placeholder="Email or phone number" autocomplete="email" inputmode="email"
              class="w-full border border-gray-300 rounded-full px-4 py-3 text-sm text-gray-900 placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-orange-400" />
          </div>

          <p :if={@contact_error} class="mt-2 text-sm text-red-600" role="alert">{@contact_error}</p>

          <button type="submit" disabled={not @contact_valid?} phx-disable-with="Saving..."
            class="mt-4 w-full rounded-full py-3.5 text-base font-semibold text-white bg-orange-500 hover:bg-orange-600 active:scale-[0.98] transition-all shadow-lg shadow-orange-500/25 disabled:bg-orange-300 disabled:shadow-none disabled:cursor-not-allowed disabled:active:scale-100">
            Notify me
          </button>
        </form>
      </div>

      <%!-- Guests: the waitlist is tied to an account --%>
      <button :if={@asking? and is_nil(@current_user_id)} type="button" phx-click="sign_in_to_notify" phx-target={@myself}
        class="mt-6 w-full rounded-full py-3.5 text-base font-semibold text-white bg-orange-500 hover:bg-orange-600 active:scale-[0.98] transition-all shadow-lg shadow-orange-500/25">
        Sign in to get notified
      </button>

      <button :if={not @asking?} type="button" phx-click="close" phx-target={@myself}
        class="mt-6 w-full rounded-full py-3.5 text-base font-semibold text-white bg-orange-500 hover:bg-orange-600 active:scale-[0.98] transition-all shadow-lg shadow-orange-500/25">
        Done
      </button>

      <button :if={@zone_state != :joined} type="button" phx-click="try_different_address" phx-target={@myself}
        class="mt-4 text-sm font-medium text-gray-600 hover:text-gray-900 underline-offset-2 hover:underline">
        Try a different address
      </button>
    </div>
    """
  end

  # ---- Step 2: Type ----

  defp type_step(assigns) do
    ~H"""
    <div class="fixed inset-0 z-[100] flex items-center justify-center p-4"
         phx-window-keydown="close" phx-key="escape" phx-target={@myself}>
      <div class="absolute inset-0 bg-black/50 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>
      <div class="relative w-full max-w-md bg-white rounded-2xl shadow-2xl overflow-hidden flex flex-col max-h-[85dvh]">
        <div class="flex items-center px-4 py-3.5 border-b border-gray-100 flex-shrink-0">
          <button phx-click="back_to_select" phx-target={@myself} aria-label="Go back"
            class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 active:scale-90 transition flex items-center justify-center text-gray-700 flex-shrink-0">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" /></svg>
          </button>
          <div class="flex-1 text-center px-2 min-w-0">
            <h3 class="text-lg font-bold text-gray-900 leading-tight">Address type</h3>
            <p :if={@pending_address} class="text-xs text-gray-900 truncate">{@pending_address}</p>
          </div>
          <button phx-click="close" phx-target={@myself}
            class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 active:scale-90 transition flex items-center justify-center text-gray-700 flex-shrink-0">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" /></svg>
          </button>
        </div>

        <div class="p-5 flex-1 overflow-y-auto">
          <div class="grid grid-cols-2 gap-3">
            <button :for={{type, label, icon} <- address_type_options()} type="button"
              phx-click="select_type" phx-value-type={type} phx-target={@myself}
              class={[
                "relative group p-4 flex flex-col justify-between h-28 rounded-2xl border transition-all text-left duration-150 active:scale-[0.97]",
                @selected_type == type && "ring-2 ring-orange-500 border-orange-500 bg-orange-50/60 shadow-sm" ||
                  "border-gray-200 bg-white text-gray-900 hover:border-gray-300 hover:shadow-md hover:-translate-y-0.5"
              ]}>
              <span :if={@selected_type == type} class="absolute top-2.5 right-2.5 w-5 h-5 rounded-full bg-orange-500 flex items-center justify-center shadow">
                <svg class="w-3.5 h-3.5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="3"><path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" /></svg>
              </span>
              <svg class={["w-6 h-6 transition-colors", @selected_type == type && "text-orange-600" || "text-gray-700"]}
                fill="none" stroke="currentColor" viewBox="0 0 24 24">{Phoenix.HTML.raw(icon)}</svg>
              <span class="font-medium text-base text-gray-900">{label}</span>
            </button>
          </div>
          <button type="button" phx-click="type_next" phx-target={@myself}
            class="w-full rounded-full py-3.5 mt-5 text-base font-semibold text-white bg-orange-500 hover:bg-orange-600 active:scale-[0.98] transition-all shadow-lg shadow-orange-500/25">
            Next
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp address_type_options do
    [
      {"house", "House", ~s(<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 12l9-9 9 9M5 10v10a1 1 0 001 1h3v-6h6v6h3a1 1 0 001-1V10" />)},
      {"apartment", "Apartment", ~s(<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 21V5a2 2 0 00-2-2H7a2 2 0 00-2 2v16m14 0H3m14 0h3M5 21H3M9 7h1m4 0h1M9 11h1m4 0h1M9 15h1m4 0h1" />)},
      {"hotel", "Hotel", ~s(<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M18 15a6 6 0 00-12 0M3 15h18m-9-6V7a1 1 0 011-1h1a1 1 0 011 1v1M4 19h16" />)},
      {"office", "Office", ~s(<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 21V5a2 2 0 012-2h4a2 2 0 012 2v16m-8 0h8m-8 0H3a1 1 0 01-1-1v-4a1 1 0 011-1h5m8 0h5a1 1 0 011 1v4a1 1 0 01-1 1h-5M10 7h4m-4 4h4" />)},
      {"other", "Other", ~s(<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17.657 16.657L13.414 20.9a1.998 1.998 0 01-2.827 0l-4.244-4.243a8 8 0 1111.314 0zM15 11a3 3 0 11-6 0 3 3 0 016 0z" />)}
    ]
  end

  # ---- Step 3: Details ----

  defp details_step(assigns) do
    ~H"""
    <div class="fixed inset-0 z-[100] flex items-center justify-center p-4"
         phx-window-keydown="close" phx-key="escape" phx-target={@myself}>
      <div class="absolute inset-0 bg-black/50 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>
      <div class="relative w-full max-w-md bg-white rounded-2xl shadow-2xl overflow-hidden flex flex-col max-h-[85dvh]">
        <div class="flex items-center px-4 py-3.5 border-b border-gray-100 flex-shrink-0">
          <button phx-click="back_to_type" phx-target={@myself} aria-label="Go back"
            class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 active:scale-90 transition flex items-center justify-center text-gray-700 flex-shrink-0">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" /></svg>
          </button>
          <div class="flex-1 text-center px-2 min-w-0">
            <h3 class="text-lg font-bold text-gray-900 leading-tight">Address details</h3>
            <p :if={@pending_address} class="text-xs text-gray-900 truncate">{@pending_address}</p>
          </div>
          <button phx-click="close" phx-target={@myself}
            class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 active:scale-90 transition flex items-center justify-center text-gray-700 flex-shrink-0">
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" /></svg>
          </button>
        </div>

        <iframe title="Address map"
          src={"https://www.google.com/maps?q=#{URI.encode(@pending_address || "")}&output=embed"}
          class="w-full h-32 border-0" loading="lazy" referrerpolicy="no-referrer-when-downgrade">
        </iframe>

        <form id="address-details-form" phx-change="update_details" phx-submit="save_address" phx-target={@myself} class="p-5 flex-1 overflow-y-auto">
          <p class="text-sm font-bold text-gray-900 mb-2">Address</p>
          <input type="text" name="address" value={@pending_address} placeholder="e.g. 1875 18th St NW"
            class="w-full border border-gray-300 rounded-2xl px-3.5 py-3 text-sm text-gray-900 placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-orange-400" />

          <div :if={@selected_type == "apartment"} class="mt-3">
            <p class="text-sm font-bold text-gray-900 mb-2">Apartment / Unit number</p>
            <input type="text" name="unit_number" value={@unit_number} placeholder="e.g. Apt 4B"
              class="w-full border border-gray-300 rounded-2xl px-3.5 py-3 text-sm text-gray-900 placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-orange-400" />
          </div>

          <p class="text-sm font-bold text-gray-900 mt-6 mb-2">Delivery preferences</p>
          <div class="space-y-2">
            <button type="button" phx-click="update_details" phx-value-delivery_preference="leave_at_door" phx-target={@myself}
              class={["relative w-full flex items-center gap-3 p-3.5 rounded-2xl border transition-all text-left duration-150 active:scale-[0.98]",
                @delivery_preference == "leave_at_door" && "ring-2 ring-orange-500 border-orange-500 bg-orange-50/60" || "border-gray-200 bg-white hover:border-gray-300"]}>
              <svg class={["w-6 h-6 flex-shrink-0", @delivery_preference == "leave_at_door" && "text-orange-600" || "text-gray-700"]}
                fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 12h3m3-6v6l-4 4m4-10l4 4h3m-8 6H8m3 0h4m-3 0h3m-3-6V6m4 6l4 4m-4-4h2" /></svg>
              <span class="text-base text-gray-900 font-medium">Leave at door</span>
              <span :if={@delivery_preference == "leave_at_door"} class="ml-auto w-5 h-5 rounded-full bg-orange-500 flex items-center justify-center shadow">
                <svg class="w-3.5 h-3.5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="3"><path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" /></svg>
              </span>
            </button>
            <button type="button" phx-click="update_details" phx-value-delivery_preference="meet_at_location" phx-target={@myself}
              class={["relative w-full flex items-center gap-3 p-3.5 rounded-2xl border transition-all text-left duration-150 active:scale-[0.98]",
                @delivery_preference == "meet_at_location" && "ring-2 ring-orange-500 border-orange-500 bg-orange-50/60" || "border-gray-200 bg-white hover:border-gray-300"]}>
              <svg class={["w-6 h-6 flex-shrink-0", @delivery_preference == "meet_at_location" && "text-orange-600" || "text-gray-700"]}
                fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17.657 16.657L13.414 20.9a1.998 1.998 0 01-2.827 0l-4.244-4.243a8 8 0 1111.314 0zM15 11a3 3 0 11-6 0 3 3 0 016 0z" /></svg>
              <span class="text-base text-gray-900 font-medium">Meet at location</span>
              <span :if={@delivery_preference == "meet_at_location"} class="ml-auto w-5 h-5 rounded-full bg-orange-500 flex items-center justify-center shadow">
                <svg class="w-3.5 h-3.5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="3"><path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" /></svg>
              </span>
            </button>
          </div>

          <p class="text-sm font-bold text-gray-900 mt-6 mb-2">Delivery instructions</p>
          <textarea name="delivery_instructions" rows="3" placeholder="e.g. ring the bell after dropoff, leave next to the porch, call upon arrival, etc."
            class="w-full border border-gray-300 rounded-2xl px-3.5 py-3 text-sm text-gray-900 placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-orange-400 resize-none">{@delivery_instructions}</textarea>
          <p class="text-xs text-gray-500 mt-1.5">Do not add order changes or requests here.</p>

          <hr class="my-6 border-gray-100" />
          <p class="text-sm font-bold text-gray-900 mb-2">Personal label</p>
          <div class="flex flex-wrap gap-2">
            <button :for={p <- ~w(none home work custom)} type="button" phx-click="select_label" phx-value-label={p} phx-target={@myself}
              class={["px-4 py-2 rounded-full text-sm font-medium capitalize transition",
                @personal_label == p && "bg-gray-900 text-white" || "bg-gray-100 text-gray-900 hover:bg-gray-200"]}>
              {p}
            </button>
          </div>
          <input :if={@personal_label == "custom"} type="text" name="custom_label" value={@custom_label}
            phx-change="update_custom_label" phx-target={@myself} placeholder="e.g. hotel, office, gym"
            class="mt-2 w-full border border-gray-300 rounded-2xl px-3.5 py-3 text-sm text-gray-900 placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-orange-400" />
          <p class="text-xs text-gray-500 mt-1.5">Only you can see this.</p>

          <hr class="my-6 border-gray-100" />
          <div class="flex items-center gap-3">
            <input type="checkbox" name="is_gifting" value="true" checked={@is_gifting}
              class="w-5 h-5 rounded border-gray-300 text-orange-500 focus:ring-orange-400" />
            <div class="flex-1">
              <p class="text-sm font-bold text-gray-900">I'm sending a gift</p>
              <p class="text-xs text-gray-500">Add a card and note at checkout</p>
            </div>
          </div>
        </form>

        <div class="p-4 border-t border-gray-100 flex-shrink-0">
          <p :if={@save_error} class="text-sm text-red-600 mb-2 text-center">{@save_error}</p>
          <button type="button" phx-click="save_address" phx-target={@myself}
            class="w-full rounded-full py-3.5 text-base font-semibold text-white bg-orange-500 hover:bg-orange-600 active:scale-[0.98] transition-all shadow-lg shadow-orange-500/25">
            Save address
          </button>
        </div>
      </div>
    </div>
    """
  end

  # ---------- events ----------

  @impl true
  def handle_event("close", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: false)
    {:noreply, socket}
  end

  def handle_event("search_query", %{"query" => value}, socket) do
    cond do
      value == socket.assigns.query ->
        {:noreply, socket}

      String.length(String.trim(value)) < 3 ->
        {:noreply, assign(socket, query: value, suggestions: [], select_error: nil)}

      true ->
        suggestions = Geocoding.autocomplete(value, socket.assigns.places_session)
        {:noreply, assign(socket, query: value, suggestions: suggestions, select_error: nil)}
    end
  end

  def handle_event("noop", _params, socket), do: {:noreply, socket}

  def handle_event("clear_query", _params, socket) do
    {:noreply, assign(socket, query: "", suggestions: [], select_error: nil)}
  end

  # Zone check runs on selection, not while typing, so the suggestions stay fast.
  def handle_event("add_new_address", %{"address" => address, "place_id" => place_id}, socket) do
    result = Geocoding.place_details(place_id, socket.assigns.places_session)
    # A details call ends the Places billing session; the next search starts a new one.
    socket = assign(socket, places_session: Ecto.UUID.generate())

    case result do
      {:ok, place} ->
        case Addresses.check_zone(place) do
          :ok ->
            {:noreply,
             assign(socket,
               step: :type,
               pending_address: address,
               pending_meta: Map.put(place, :display, address),
               query: "",
               suggestions: [],
               select_error: nil
             )}

          {:error, reason} ->
            {:noreply, show_zone_panel(socket, reason, address, place)}
        end

      {:error, :geocode_failed} ->
        {:noreply, assign(socket, select_error: "We couldn't find that address. Try another one.")}
    end
  end

  def handle_event("try_different_address", _params, socket) do
    {:noreply,
     assign(socket,
       zone_state: nil,
       zone_info: nil,
       contact_error: nil,
       query: "",
       suggestions: [],
       select_error: nil,
       places_session: Ecto.UUID.generate()
     )}
  end

  def handle_event("change_contact", _params, socket) do
    {:noreply, assign(socket, editing_contact: true)}
  end

  def handle_event("validate_contact", %{"contact" => contact}, socket) do
    {:noreply, assign(socket, contact: contact, contact_valid?: Udo.ZoneInterest.valid_contact?(contact), contact_error: nil)}
  end

  def handle_event("notify_me", params, socket) do
    contact = params["contact"] || socket.assigns.contact
    info = socket.assigns.zone_info || %{}

    attrs = %{
      contact: contact,
      address: info[:address],
      city: info[:city],
      zip_code: info[:zip],
      latitude: info[:lat],
      longitude: info[:lng],
      reason: if(socket.assigns.zone_state == :paused, do: "paused", else: "out_of_zone")
    }

    case socket.assigns.current_user_id && ZoneInterests.join(socket.assigns.current_user_id, attrs) do
      {:ok, status} when status in [:joined, :already] ->
        {:noreply, assign(socket, zone_state: status, contact: contact)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, contact_error: friendly_error(changeset), editing_contact: true)}

      _ ->
        {:noreply, assign(socket, contact_error: "Please sign in to get notified.")}
    end
  end

  def handle_event("sign_in_to_notify", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: false, show_signin_modal: true)
    {:noreply, socket}
  end

  # def handle_event("select_saved_address", %{"address" => address}, socket) do
  #   send(self(), {:address_selected, %{display: address}})
  #   send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: false)
  #   {:noreply, socket}
  # end

  def handle_event("select_saved_address", %{"id" => address_id}, socket) do
    address = Enum.find(socket.assigns.saved_addresses, &(&1.id == address_id))

    # Older saved addresses may have no coordinates; check_saved_address geocodes and saves them.
    case address && Addresses.check_saved_address(address) do
      nil ->
        {:noreply, socket}

      {:ok, _address} ->
        case Addresses.set_default_address(socket.assigns.current_user_id, address_id) do
          {:ok, _} ->
            send(self(), {:address_selected, %{display: address.display}})
            send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: false)
            {:noreply, socket}

          {:error, _reason} ->
            {:noreply, assign(socket, select_error: "Could not set default address. Please try again.")}
        end

      {:error, :geocode_failed} ->
        {:noreply, assign(socket, select_error: Copy.geocode_failed_message())}

      {:error, {:out_of_zone, place}} ->
        {:noreply, show_zone_panel(socket, {:out_of_zone, place}, address.display, place)}

      {:error, :paused} ->
        {:noreply, show_zone_panel(socket, :paused, address.display, nil)}
    end
  end

  def handle_event("edit_address", %{"id" => _id}, socket) do
    # TODO backend hookup: pre-fill from the real saved address and enter at :type
    {:noreply, socket}
  end

  def handle_event("back_to_select", _params, socket) do
    {:noreply, assign(socket, step: :select, pending_address: nil, pending_meta: nil)}
  end

  def handle_event("select_type", %{"type" => type}, socket) do
    socket =
      if type != "apartment" do
        assign(socket, selected_type: type, unit_number: "")
      else
        assign(socket, selected_type: type)
      end

    {:noreply, socket}
  end

  def handle_event("type_next", _params, socket) do
    {:noreply, assign(socket, step: :details)}
  end

  def handle_event("back_to_type", _params, socket) do
    {:noreply, assign(socket, step: :type)}
  end

  def handle_event("update_details", params, socket) do
    socket =
      socket
      |> maybe_assign(:pending_address, params["address"])
      |> maybe_assign(:unit_number, params["unit_number"])
      |> maybe_assign(:delivery_preference, params["delivery_preference"])
      |> maybe_assign(:delivery_instructions, params["delivery_instructions"])
      |> assign(:is_gifting, params["is_gifting"] == "true")

    {:noreply, socket}
  end

  def handle_event("select_label", %{"label" => label}, socket) do
    {:noreply, assign(socket, personal_label: label)}
  end

  def handle_event("update_custom_label", %{"custom_label" => custom}, socket) do
    {:noreply, assign(socket, custom_label: custom)}
  end

  def handle_event("save_address", _params, socket) do
    resolved_label =
      case socket.assigns.personal_label do
        "custom" -> if String.trim(socket.assigns.custom_label) == "", do: "custom", else: socket.assigns.custom_label
        other -> other
      end

    attrs = %{
      "display" => socket.assigns.pending_address,
      "address_type" => socket.assigns.selected_type,
      "unit_number" => socket.assigns.unit_number,
      "delivery_preference" => socket.assigns.delivery_preference,
      "instructions" => socket.assigns.delivery_instructions,
      "is_gifting" => socket.assigns.is_gifting,
      "is_default" => true # <-- ONLY ADD THIS LINE
    }

    # Coordinates from our own place_details call are trusted, but only while the
    # address text is still the one that was picked. If it was edited on the details
    # step, the server geocodes the new text instead.
    meta = socket.assigns.pending_meta

    {attrs, opts} =
      if meta && meta.display == socket.assigns.pending_address do
        {Map.merge(attrs, %{"latitude" => meta.lat, "longitude" => meta.lng, "zip" => meta[:zip]}), [trusted_coords: true]}
      else
        {attrs, []}
      end

    case socket.assigns.current_user_id do
      nil ->
        {:noreply, assign(socket, save_error: "You must be signed in to save an address.")}

      user_id ->
        case Addresses.create_address(user_id, attrs, opts) do
          {:ok, address} ->
            result = %{
              id: address.id,
              display: address.display,
              address_type: address.address_type,
              unit_number: address.unit_number,
              instructions: address.instructions,
              delivery_preference: address.delivery_preference,
              label: resolved_label,
              is_gifting: address.is_gifting,
              is_default: address.is_default
            }

            send(self(), {:address_selected, result})
            send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: false)
            {:noreply, assign(socket, save_error: nil)}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, assign(socket, save_error: friendly_error(changeset))}

          {:error, :geocode_failed} ->
            {:noreply, assign(socket, save_error: Copy.geocode_failed_message())}

          # The server is the final check (e.g. the address was edited after picking it)
          {:error, {:out_of_zone, place}} ->
            {:noreply, socket |> assign(step: :select) |> show_zone_panel({:out_of_zone, place}, socket.assigns.pending_address, place)}

          {:error, :paused} ->
            {:noreply, socket |> assign(step: :select) |> show_zone_panel(:paused, socket.assigns.pending_address, meta)}
        end
    end
  end

  # Swaps the search body for the out-of-zone / paused panel. Skips the ask when
  # the user is already on the list for that area.
  defp show_zone_panel(socket, reason, address, place) do
    place = place || %{}

    info = %{
      address: address,
      city: place[:city],
      zip: place[:zip],
      lat: place[:lat],
      lng: place[:lng]
    }

    state =
      cond do
        ZoneInterests.on_list?(socket.assigns.current_user_id, info) -> :already
        reason == :paused -> :paused
        true -> :out_of_zone
      end

    assign(socket,
      zone_state: state,
      zone_info: info,
      contact_error: nil,
      select_error: nil,
      suggestions: [],
      query: ""
    )
  end

  defp friendly_error(%Ecto.Changeset{} = changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        to_string(Map.get(opts, String.to_existing_atom(key), key))
      end)
    end)
    |> Enum.map(fn {field, msgs} -> "#{field} #{Enum.join(msgs, ", ")}" end)
    |> Enum.join("; ")
  end

  defp maybe_assign(socket, _key, nil), do: socket
  defp maybe_assign(socket, key, value), do: assign(socket, key, value)
end
