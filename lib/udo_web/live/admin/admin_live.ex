defmodule UdoWeb.AdminLive do
  use UdoWeb, :live_view
  require Logger

  # Each card below is its own function component, so each one can show
  # whatever it needs. They all share the same expandable shell (`card/1`).

  on_mount {__MODULE__, :require_admin}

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
  defp user_label(user), do: "user #{user.id}"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Admin · U-DO",
       expanded_id: nil,
       notification_text: "",
       sending: false,
       sent_notifications: [],
       social_login: Udo.Auth.social_enabled?()
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("toggle_card", %{"id" => id}, socket) do
    expanded_id = if socket.assigns.expanded_id == id, do: nil, else: id
    {:noreply, assign(socket, expanded_id: expanded_id)}
  end

  def handle_event("toggle_social_login", _params, socket) do
    on = not socket.assigns.social_login
    {:ok, _} = Udo.Auth.set_social_enabled(on)
    Logger.info("[admin] Google/Apple login turned #{if on, do: "on", else: "off"} by #{user_label(socket.assigns.current_user)}")
    {:noreply, assign(socket, social_login: on)}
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
        <.social_login_card expanded_id={@expanded_id} on={@social_login} />
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Cards
  # ---------------------------------------------------------------------------

  attr :expanded_id, :string
  attr :on, :boolean

  # Google/Apple buttons on the web sign-in and in all four apps (apps pick it up on next launch).
  defp social_login_card(assigns) do
    ~H"""
    <.card id="social-login" icon="🔑" title="Google & Apple login" expanded_id={@expanded_id}>
      <:summary>
        <p class={["text-sm font-semibold", if(@on, do: "text-green-600", else: "text-gray-500")]}>
          {if @on, do: "On", else: "Off"}
        </p>
      </:summary>

      <p class="text-sm text-gray-600">
        Shows "Continue with Apple / Google" under the phone login on the website and in the apps.
        Phone login always stays on. Apps see a change the next time they open.
      </p>
      <button
        type="button"
        phx-click="toggle_social_login"
        class={[
          "px-4 py-2 rounded-lg text-sm font-semibold shadow-sm transition",
          if(@on, do: "bg-gray-200 text-gray-800 hover:bg-gray-300", else: "bg-orange-500 text-white hover:bg-orange-600")
        ]}
      >
        {if @on, do: "Turn off", else: "Turn on"}
      </button>
    </.card>
    """
  end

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
