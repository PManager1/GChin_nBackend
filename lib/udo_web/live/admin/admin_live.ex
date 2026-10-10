defmodule UdoWeb.AdminLive do
  use UdoWeb, :live_view
  require Logger

  # Each card below is its own function component, so each one can show
  # whatever it needs. They all share the same expandable shell (`card/1`).

  on_mount {__MODULE__, :require_admin}

  # Copies of the cards on the SUS-this admin home (SUS-this/src/routes/admin/+page.svelte).
  # Cards only: their pages still live in SUS-this, so links open it on port 5000.
  # A link tagged :here is a page already copied into this app (e.g. /admin/orders).
  @sus_base "http://localhost:5000"

  @sus_cards [
    %{icon: "👥", title: "Users Management", description: "CRUD operations for users and profiles.", links: [{"Open Users Page →", "/admin/users", :here}]},
    %{icon: "➕", title: "Add Food Item", description: "Add new food items to restaurant menus with images and pricing.", badge: "PAGE", links: [{"Open Page →", "/AddFoodItem/"}]},
    %{icon: "🏷️", title: "Food Categories", description: "Manage shared food categories that appear on /addfooditem. Edit, delete, and toggle on/off.", badge: "PAGE", links: [{"Open Admin Page →", "/foodcategories/"}]},
    %{icon: "🧑‍🍳", title: "Restaurant Owners", description: "View all users and their linked restaurants. Click to expand restaurant details.", badge: "PAGE", links: [{"Open Restaurant Owners →", "/admin/restaurant-owners/"}]},
    %{icon: "🗂️", title: "Categories", description: "Manage service categories with toggle on/off."},
    %{icon: "🍽️", title: "Restaurants", description: "Browse and filter restaurants by category.", badge: "API"},
    %{icon: "📋", title: "All Services", description: "View, enable & disable all service categories available on the platform.", badge: "PAGE", links: [{"Open Services Page →", "/admin/services"}]},
    %{icon: "🏢", title: "Brands", description: "Manage enterprise brands — Pizza Hut, Safeway, Taco Bell. Brands, locations, menus & catalogs.", badge: "PAGE", links: [{"Open Brands →", "/admin/brands"}, {"open BrandInfo", "/admin/brandinfo"}]},
    %{icon: "🧾", title: "Orders", description: "View all brand orders — grocery, restaurant, pharmacy, and convenience store orders with status tracking.", badge: "PAGE", links: [{"Open Orders →", "/admin/orders", :here}]},
    %{icon: "🎁", title: "AppData", description: "User analytics, referral tracking, and campus logistics.", badge: "PAGE", links: [{"Open Rewards →", "/admin/rewards"}, {"Open AppData →", "/admin/appdata"}]},
    %{icon: "📍", title: "Downloads", description: "View where users opened the app after download.", badge: "PAGE", links: [{"Open Downloads →", "/admin/downloads"}]},
    %{icon: "🗺️", title: "Zone Interests", description: "View user signups for neighborhoods not yet in delivery zones.", badge: "PAGE", links: [{"Open Zone Interests →", "/admin/zone-interests", :here}]},
    %{icon: "🛟", title: "Customer Service", description: "Customer service management and support tools.", badge: "PAGE", links: [{"Open Customer Service →", "/customerService"}]},
    %{icon: "💲", title: "Fin Models", description: "Internal financial modeling — DD comparison, profit calculator, driver perspective.", badge: "PAGE", links: [{"Open Internal Model →", "/Model-Internal"}]},
    %{icon: "🔔", title: "Push Notifications", description: "Send push notifications to iOS users."},
    %{icon: "🔍", title: "Search Overlay API", description: "CRUD + toggle for search overlay items."},
    %{icon: "🖼️", title: "Profile Images", description: "Update provider profile images."},
    %{icon: "✉️", title: "Early Access Signups", description: "View all teaser signups from the /t landing page.", badge: "PAGE", links: [{"Open Signups Page →", "/admin/early-access/"}]},
    %{icon: "🔎", title: "Search Overlay Items", description: "Toggle search suggestions on/off. Manage recent, popular & trending items.", badge: "LIVE", links: [{"Open Admin Page →", "/searchOverlayAdmin/"}]},
    %{icon: "⬆️", title: "App updates - Min Version", description: "Force users to update when their app version is below the minimum."}
  ]

  # Admins only (Udo.Admin.AdminUsers.admin?/1). Everyone else is sent home.
  def on_mount(:require_admin, _params, _session, socket) do
    user = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(user) do
      Logger.info("[push] /admin opened by #{user_label(user)}")
      {:cont, socket}
    else
      Logger.info("[push] /admin denied for #{user_label(user)} (not in ADMIN_USERS / no admin role)")
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "You don't have access to that page.")
       |> Phoenix.LiveView.redirect(to: ~p"/")}
    end
  end

  defp user_label(nil), do: "anonymous"
  defp user_label(user), do: "user #{user.id} (#{user.phone || user.email})"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Admin · U-DO",
       expanded_id: nil,
       notification_text: "",
       sending: false,
       sent_notifications: []
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("toggle_card", %{"id" => id}, socket) do
    expanded_id = if socket.assigns.expanded_id == id, do: nil, else: id
    {:noreply, assign(socket, expanded_id: expanded_id)}
  end

  def handle_event("notification_change", %{"message" => text}, socket) do
    {:noreply, assign(socket, notification_text: text)}
  end

  def handle_event("send_provider_notification", %{"message" => text}, socket) do
    Logger.info(
      "[push] Send clicked by #{user_label(socket.assigns[:current_user])}: " <>
        "#{String.length(String.trim(text))} chars, already sending: #{socket.assigns.sending}"
    )

    case String.trim(text) do
      "" ->
        {:noreply, put_flash(socket, :error, "Type a message before sending.")}

      _message when socket.assigns.sending ->
        {:noreply, socket}

      message ->
        {:noreply,
         socket
         |> assign(sending: true)
         |> start_async(:push, fn -> {message, Udo.Push.send_to_providers(message)} end)}
    end
  end

  @impl true
  def handle_async(:push, {:ok, {message, result}}, socket) do
    Logger.info("[push] Send finished: #{inspect(result)}")
    sent = %{body: message, sent_at: DateTime.utc_now(), result: result}

    {:noreply,
     socket
     |> assign(sending: false, notification_text: "", sent_notifications: [sent | socket.assigns.sent_notifications])
     |> put_flash(if(result.sent > 0, do: :info, else: :error), push_summary(result))}
  end

  def handle_async(:push, {:exit, reason}, socket) do
    Logger.error("[push] Send crashed: #{inspect(reason)}")
    {:noreply,
     socket
     |> assign(sending: false)
     |> put_flash(:error, "Sending failed: #{inspect(reason)}")}
  end

  defp push_summary(%{total: 0}), do: "No providers are logged into U-DO Pro right now."

  defp push_summary(r) do
    "Sent to #{r.sent} of #{r.total} devices (#{r.ios} iOS, #{r.android} Android)" <>
      if(r.failed > 0, do: ", #{r.failed} failed", else: "") <>
      if(r.skipped > 0, do: ", #{r.skipped} skipped (push keys not configured)", else: "") <>
      "."
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="mb-8">
        <div class="flex flex-wrap items-center gap-x-4 gap-y-2">
          <h1 class="text-2xl sm:text-3xl font-bold text-gray-900">Admin Dashboard</h1>
          <a href="http://localhost:5000/admin/brands" target="_blank" rel="noopener noreferrer"
            class="text-sm font-semibold text-orange-600 hover:text-orange-700 hover:underline">
            Brands ↗
          </a>
          <a href="http://localhost:5000/admin" target="_blank" rel="noopener noreferrer"
            class="text-sm font-semibold text-orange-600 hover:text-orange-700 hover:underline">
            Admin (5000) ↗
          </a>
        </div>
        <p class="text-sm text-gray-500 mt-1">Click a card to see more details</p>
      </div>

      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6 items-start">
        <.orders_card expanded_id={@expanded_id} />
        <.notify_providers_card
          expanded_id={@expanded_id}
          text={@notification_text}
          sending={@sending}
          sent={@sent_notifications}
        />
        <.active_users_card expanded_id={@expanded_id} />

        <.drivers_card expanded_id={@expanded_id} />
        <.stores_card expanded_id={@expanded_id} />
        <.delivery_time_card expanded_id={@expanded_id} />

        <.reviews_card expanded_id={@expanded_id} />
        <.refunds_card expanded_id={@expanded_id} />
        <.support_card expanded_id={@expanded_id} />

        <.promos_card expanded_id={@expanded_id} />
        <.abandoned_carts_card expanded_id={@expanded_id} />
        <.zones_card expanded_id={@expanded_id} />
      </div>

      <h2 class="mt-10 mb-4 text-lg font-semibold text-gray-800">From SUS-this admin</h2>
      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6 items-start">
        <.link_card :for={c <- sus_cards()} {c} />
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Cards
  # ---------------------------------------------------------------------------

  defp orders_card(assigns) do
    ~H"""
    <.card id="orders" icon="📦" title="1 -----------" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">128</p></:summary>
      <.rows items={["Pending: 23", "In transit: 41", "Completed: 64"]} />
      <p class="text-sm text-gray-600">Peak hour was 6–7 PM.</p>
      <.bars />
    </.card>
    """
  end

  attr :expanded_id, :string
  attr :text, :string
  attr :sending, :boolean, default: false
  attr :sent, :list

  defp notify_providers_card(assigns) do
    ~H"""
    <.card id="notify-providers" icon="🔔" title="Send Notification to All Providers" expanded_id={@expanded_id}>
      <:summary>
        <p class="text-sm text-gray-600">
          {length(@sent)} sent this session
        </p>
      </:summary>

      <form phx-submit="send_provider_notification" phx-change="notification_change" class="space-y-3">
        <textarea
          name="message"
          rows="4"
          placeholder="Type your message to all providers…"
          class="w-full rounded-xl border border-gray-200 bg-gray-50 px-3 py-2 text-sm text-gray-900 focus:border-orange-400 focus:ring-2 focus:ring-orange-200 focus:outline-none"
        >{@text}</textarea>
        <div class="flex items-center justify-between">
          <span class="text-xs text-gray-400">{String.length(@text)} characters</span>
          <button
            type="submit"
            disabled={@sending or String.trim(@text) == ""}
            class="px-4 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
          >
            {if @sending, do: "Sending…", else: "Send"}
          </button>
        </div>
      </form>

      <div :if={@sent != []} class="pt-2">
        <p class="text-xs font-semibold uppercase tracking-wide text-gray-400 mb-2">Recently sent</p>
        <div class="space-y-2 max-h-40 overflow-y-auto">
          <div :for={n <- @sent} class="rounded-lg bg-gray-50 px-3 py-2">
            <p class="text-sm text-gray-800">{n.body}</p>
            <p class="text-[11px] text-gray-400">
              {Calendar.strftime(n.sent_at, "%b %d, %I:%M %p")} UTC · {n.result.sent}/{n.result.total} devices
            </p>
          </div>
        </div>
      </div>
    </.card>
    """
  end

  defp active_users_card(assigns) do
    ~H"""
    <.card id="active-users" icon="🧑‍🤝‍🧑" title="2 ----------- Users" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">1,942</p></:summary>
      <.rows items={["New signups: 87", "Returning: 1,855", "Churned: 12"]} />
      <p class="text-sm text-gray-600">Most active area: Washington, DC.</p>
    </.card>
    """
  end

  defp drivers_card(assigns) do
    ~H"""
    <.card id="drivers" icon="🛵" title="-----------3 Online" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">56</p></:summary>
      <.rows items={["On delivery: 38", "Idle: 18", "Avg rating: 4.8"]} />
      <p class="text-sm text-gray-600">3 drivers flagged for late deliveries.</p>
    </.card>
    """
  end

  defp stores_card(assigns) do
    ~H"""
    <.card id="stores" icon="🏬" title="-----------5" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">73</p></:summary>
      <.rows items={["Open now: 61", "Closed: 12", "Pending approval: 4"]} />
      <p class="text-sm text-gray-600">Newest store: Fresh Mart.</p>
    </.card>
    """
  end

  defp delivery_time_card(assigns) do
    ~H"""
    <.card id="delivery-time" icon="⏱️" title="Avg Delivery Time" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">32 min</p></:summary>
      <.rows items={["Standard: 38 min", "Priority: 24 min", "Scheduled: on time 96%"]} />
      <.bars />
    </.card>
    """
  end

  defp reviews_card(assigns) do
    ~H"""
    <.card id="reviews" icon="⭐" title="Reviews" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">4.7</p></:summary>
      <.rows items={["5 stars: 812", "4 stars: 203", "1–3 stars: 41"]} />
      <p class="text-sm text-gray-600">Top complaint: missing items.</p>
    </.card>
    """
  end

  defp refunds_card(assigns) do
    ~H"""
    <.card id="refunds" icon="🔁" title="Refunds" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">9</p></:summary>
      <.rows items={["Approved: 6", "Pending: 2", "Denied: 1"]} />
      <p class="text-sm text-gray-600">Total refunded: $214.50.</p>
    </.card>
    """
  end

  defp support_card(assigns) do
    ~H"""
    <.card id="support" icon="💬" title="Support Chats" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">34</p></:summary>
      <.rows items={["Open: 7", "Resolved: 27", "Avg response: 2 min"]} />
    </.card>
    """
  end

  defp promos_card(assigns) do
    ~H"""
    <.card id="promos" icon="🏷️" title="Promos Used" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">211</p></:summary>
      <.rows items={["WELCOME10: 120", "FREESHIP: 64", "FALL25: 27"]} />
      <p class="text-sm text-gray-600">FALL25 expires Oct 31.</p>
    </.card>
    """
  end

  defp abandoned_carts_card(assigns) do
    ~H"""
    <.card id="abandoned-carts" icon="🛒" title="Abandoned Carts" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">47</p></:summary>
      <.rows items={["Avg cart value: $42", "Recovered: 11", "Reminder emails sent: 36"]} />
    </.card>
    """
  end

  defp zones_card(assigns) do
    ~H"""
    <.card id="zones" icon="📍" title="Delivery Zones" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">8</p></:summary>
      <.rows items={["Busiest: Downtown", "Slowest: Northeast", "New zone planned: Arlington"]} />
    </.card>
    """
  end

  # ---------------------------------------------------------------------------
  # Shared building blocks
  # ---------------------------------------------------------------------------

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :expanded_id, :string, default: nil
  slot :summary
  slot :inner_block, required: true

  # Only the header toggles the card, so inputs inside the body stay clickable.
  defp card(assigns) do
    assigns = assign(assigns, :expanded, assigns.expanded_id == assigns.id)

    ~H"""
    <div class={[
      "bg-white rounded-2xl border shadow-sm p-6 transition-all duration-300 hover:shadow-lg",
      if(@expanded, do: "border-orange-400 ring-2 ring-orange-200", else: "border-gray-200")
    ]}>
      <div
        phx-click="toggle_card"
        phx-value-id={@id}
        class="flex items-start justify-between gap-3 cursor-pointer select-none"
      >
        <div class="flex items-center gap-3 min-w-0">
          <div class="w-12 h-12 flex-shrink-0 rounded-xl bg-orange-50 flex items-center justify-center text-2xl">
            {@icon}
          </div>
          <div class="min-w-0">
            <p class="text-sm font-medium text-gray-500">{@title}</p>
            {render_slot(@summary)}
          </div>
        </div>
        <svg
          class={["w-5 h-5 flex-shrink-0 text-gray-400 transition-transform", @expanded && "rotate-180"]}
          fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"
        >
          <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
        </svg>
      </div>

      <%!-- grid-rows 0fr -> 1fr animates the height within the same card --%>
      <div class={[
        "grid transition-all duration-300 ease-in-out",
        if(@expanded, do: "grid-rows-[1fr] opacity-100", else: "grid-rows-[0fr] opacity-0")
      ]}>
        <div class="overflow-hidden">
          <div class="mt-5 pt-5 border-t border-gray-100 space-y-2">
            {render_slot(@inner_block)}
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp sus_cards, do: @sus_cards

  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :badge, :string, default: nil
  attr :links, :list, default: []

  # Static card (no toggle, no body) for the SUS-this copies.
  defp link_card(assigns) do
    assigns = assign(assigns, :base, @sus_base)

    ~H"""
    <div class="bg-white rounded-2xl border border-gray-200 shadow-sm p-6 transition-all duration-300 hover:shadow-lg">
      <div class="flex items-start gap-3">
        <div class="w-12 h-12 flex-shrink-0 rounded-xl bg-orange-50 flex items-center justify-center text-2xl">
          {@icon}
        </div>
        <div class="min-w-0">
          <p class="font-semibold text-gray-900">{@title}</p>
          <p class="text-sm text-gray-500 mt-1">{@description}</p>
          <span :if={@badge} class="inline-block mt-2 text-xs font-medium text-orange-600 bg-orange-50 px-2 py-1 rounded-full">
            {@badge}
          </span>
          <div :if={@links != []} class="flex flex-wrap items-center gap-3 mt-2">
            <a
              :for={link <- @links}
              href={link_href(@base, link)}
              target="_blank"
              rel="noopener noreferrer"
              class="text-sm font-semibold text-orange-600 hover:text-orange-700 hover:underline"
            >
              {elem(link, 0)}
            </a>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp link_href(_base, {_label, path, :here}), do: path
  defp link_href(base, {_label, path}), do: base <> path

  attr :items, :list, required: true

  defp rows(assigns) do
    ~H"""
    <div :for={item <- @items} class="rounded-lg bg-gray-50 px-3 py-2 text-sm font-medium text-gray-800">
      {item}
    </div>
    """
  end

  defp bars(assigns) do
    ~H"""
    <div class="h-20 rounded-xl bg-gradient-to-r from-orange-50 to-orange-100 flex items-end gap-1.5 p-2">
      <div :for={h <- [40, 65, 30, 80, 55, 90, 70]} class="flex-1 rounded-t bg-orange-400" style={"height: #{h}%"}></div>
    </div>
    """
  end
end
