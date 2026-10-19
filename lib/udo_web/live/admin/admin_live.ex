defmodule UdoWeb.AdminLive do
  use UdoWeb, :live_view
  require Logger

  # Each card below is its own function component, so each one can show
  # whatever it needs. They all share the same expandable shell (`card/1`).

  on_mount {__MODULE__, :require_admin}

  # Copies of the cards on the SUS-this admin home (SUS-this/src/routes/admin/+page.svelte).
  # Cards only: their pages still live in SUS-this, so links open it on port 5000.
  # A link tagged :here is a page already copied into this app (e.g. /a/orders).
  @sus_base "http://localhost:5000"

  @sus_cards [
    %{icon: "👥", title: "Users Management", description: "CRUD operations for users and profiles.", links: [{"Open Users Page →", "/a/users", :here}]},
    %{icon: "🤝", title: "Referrals", description: "Search users: their referral code, how many people they referred, and when.", badge: "PAGE", links: [{"Open Referrals →", "/a/refer", :here}]},
    %{icon: "➕", title: "Add Food Item", description: "Add new food items to restaurant menus with images and pricing.", badge: "PAGE", links: [{"Open Page →", "/AddFoodItem/"}]},
    %{icon: "🏷️", title: "Food Categories", description: "Manage shared food categories that appear on /addfooditem. Edit, delete, and toggle on/off.", badge: "PAGE", links: [{"Open Admin Page →", "/foodcategories/"}]},
    %{icon: "🧑‍🍳", title: "Restaurant Owners", description: "View all users and their linked restaurants. Click to expand restaurant details.", badge: "PAGE", links: [{"Open Restaurant Owners →", "/admin/restaurant-owners/"}]},
    %{icon: "🗂️", title: "Categories", description: "Manage service categories with toggle on/off."},
    %{icon: "🍽️", title: "Restaurants", description: "Browse and filter restaurants by category.", badge: "API"},
    %{icon: "📋", title: "All Services", description: "View, enable & disable all service categories available on the platform.", badge: "PAGE", links: [{"Open Services Page →", "/admin/services"}]},
    %{icon: "🏢", title: "Brands", description: "Manage enterprise brands — Pizza Hut, Safeway, Taco Bell. Brands, locations, menus & catalogs.", badge: "PAGE", links: [{"Open Brands →", "/admin/brands"}, {"open BrandInfo", "/admin/brandinfo"}]},
    %{icon: "🧾", title: "Orders offers ", description: "View all brand orders — grocery, restaurant, pharmacy, and convenience store orders with status tracking.", badge: "PAGE", links: [{"Open Orders →", "/a/orders", :here}]},
    %{icon: "🎁", title: "AppData", description: "User analytics, referral tracking, and campus logistics.", badge: "PAGE", links: [{"Open Rewards →", "/admin/rewards"}, {"Open AppData →", "/admin/appdata"}]},
    %{icon: "📍", title: "Downloads", description: "View where users opened the app after download.", badge: "PAGE", links: [{"Open Downloads →", "/admin/downloads"}]},
    %{icon: "🗺️", title: "Zone Interests", description: "View user signups for neighborhoods not yet in delivery zones.", badge: "PAGE", links: [{"Open Zone Interests →", "/a/zone-interests", :here}]},
    %{icon: "📇", title: "Leads", description: "Talk to Jay call requests and other leads. Call, then check off.", badge: "PAGE", links: [{"Open Leads →", "/a/leads", :here}]},
    %{icon: "☎️", title: "Calls", description: "Restaurant call log: status, priority, follow-ups and notes for every restaurant you call.", badge: "PAGE", links: [{"Open Calls →", "/a/calls", :here}]},
    %{icon: "🛟", title: "Customer Service", description: "Customer service management and support tools.", badge: "PAGE", links: [{"Open Customer Service →", "/a/customerService", :here}]},
    %{icon: "💲", title: "Fin Models", description: "Internal financial modeling — DD comparison, profit calculator, driver perspective.", badge: "PAGE", links: [{"Open Fin Model →", "/a/finmodel", :here},]},
    %{icon: "💵", title: "Pricing", description: "Grocery prices: delivery per mile, service fee, min fees per order and driver pay per item.", badge: "PAGE", links: [{"Open Pricing →", "/a/pricing", :here}]},
    %{icon: "🌐", title: "Site Settings", description: "Site-wide info: company name on every page, Contact Us phone and email, Talk to Jay phone and hours.", badge: "PAGE", links: [{"Open Site Settings →", "/a/sitesettings", :here}]},
    %{icon: "🤳", title: "Selfies", description: "When workers must take a selfie to go online, their latest selfies, Ask for selfie and Reject.", badge: "PAGE", links: [{"Open Selfies →", "/a/selfie", :here}]},
    %{icon: "✅", title: "Todo", description: "Admin todo list by priority: High, Mid, Low. Drag to reorder.", badge: "PAGE", links: [{"Open Todo →", "/a/todo", :here}]},
    %{icon: "🔔", title: "Push Notifications", description: "Send push notifications to iOS users."},
    %{icon: "🔍", title: "Search Overlay API", description: "CRUD + toggle for search overlay items."},
    %{icon: "✉️", title: "Early Access Signups", description: "View all teaser signups from the /t landing page.", badge: "PAGE", links: [{"Open Signups Page →", "/admin/early-access/"}]},
    %{icon: "🔎", title: "Search Overlay Items", description: "Toggle search suggestions on/off. Manage recent, popular & trending items.", badge: "LIVE", links: [{"Open Admin Page →", "/searchOverlayAdmin/"}]}
  ]

  # SUS-this cards by id ("sus-users-management", ...), so they can sit anywhere in the grid.
  @sus_list Enum.map(@sus_cards, fn c ->
              {"sus-" <> (c.title |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")), c}
            end)
  @sus_by_id Map.new(@sus_list)

  # Default order of all cards on the page (our cards, then the SUS-this ones). Admins can
  # drag any card anywhere; the order is saved for everyone in Udo.Personalize under
  # "adminDashboard" => "cardOrder".
  @card_ids ~w(orders notify-providers min-version active-users drivers stores delivery-time
               reviews refunds support promos abandoned-carts zones social-login) ++ Enum.map(@sus_list, &elem(&1, 0))

  # Titles of our cards, also used by the search bar.
  @card_titles %{

    "notify-providers" => "Send Notification to All Providers",
    "delivery-time" => "Avg Delivery Time",
    "reviews" => "Reviews",
    "refunds" => "Refunds",
    "support" => "Support Chats",
    "promos" => "Promos Used",
    "abandoned-carts" => "Abandoned Carts",
    "min-version" => "App updates - Min Version",
    "social-login" => "Google & Apple login"
  }

  # App updates - Min Version card: labels for the 4 apps (Udo.AppVersion.apps/0).
  @app_labels %{"ic" => "iOS Customer", "ip" => "iOS Pro", "ac" => "Android Customer", "ap" => "Android Pro"}

  # Admins only (Udo.Admin.AdminUsers.admin?/1). Everyone else is sent home.
  def on_mount(:require_admin, _params, _session, socket) do
    user = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(user) do
      Logger.info("[push] /a opened by #{user_label(user)}")
      {:cont, socket}
    else
      Logger.info("[push] /a denied for #{user_label(user)} (not in ADMIN_USERS / no admin role)")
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
    saved = Udo.Personalize.get()["adminDashboard"] || %{}

    {:ok,
     assign(socket,
       page_title: "Admin · #{Udo.SiteVariables.company_name()}",
       expanded_id: nil,
       search: "",
       notification_text: "",
       sending: false,
       sent_notifications: [],
       social_login: Udo.Auth.social_enabled?(),
       card_order: with_new_cards(saved["cardOrder"], @card_ids),
       # Picked orders waiting for Stripe's tax: nothing is charged until Stripe answers.
       tax: Udo.Payments.Tax.admin_summary(),
       # Leads card: red "N open" so unchecked call requests stand out.
       open_leads: Udo.Leads.count_open()
     )
     |> load_min_version(), layout: {UdoWeb.Layouts, :admin}}
  end

  # ── App updates - Min Version ──

  defp load_min_version(socket) do
    settings = Udo.AppVersion.get()

    assign(socket,
      mv_settings: settings,
      mv_seen: Udo.AppVersion.seen(),
      mv_form: settings,
      mv_errors: %{},
      mv_confirm: nil,
      msg_form: settings,
      msg_errors: %{}
    )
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

  # Sent by the .SortableCards hook after a drag. Saved for all admins.
  def handle_event("reorder_cards", %{"ids" => ids}, socket) when is_list(ids) do
    order = ordered(ids, @card_ids)
    Udo.Personalize.update(%{"adminDashboard" => %{"cardOrder" => order}})
    Logger.info("[admin] card order saved by #{user_label(socket.assigns[:current_user])}")
    {:noreply, assign(socket, card_order: order)}
  end

  def handle_event("search_cards", %{"q" => q}, socket) do
    {:noreply, assign(socket, search: q)}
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

  # Save min versions + store links. If a min goes up, ask first (see min_version_card).
  def handle_event("mv_save", %{"mv" => params}, socket) do
    errors = Udo.AppVersion.errors(params)
    socket = assign(socket, mv_form: Map.merge(socket.assigns.mv_form, params), mv_errors: errors)

    cond do
      errors != %{} -> {:noreply, socket}
      (raises = min_raises(params, socket.assigns.mv_settings)) != [] -> {:noreply, assign(socket, mv_confirm: raises)}
      true -> save_min_versions(socket, params)
    end
  end

  def handle_event("mv_confirm", _params, socket) do
    params = Map.take(socket.assigns.mv_form, Enum.flat_map(Udo.AppVersion.apps(), &["#{&1}_min_version", "#{&1}_store_url"]))
    save_min_versions(socket, params)
  end

  def handle_event("mv_cancel", _params, socket) do
    {:noreply, assign(socket, mv_confirm: nil)}
  end

  def handle_event("msg_change", %{"msg" => params}, socket) do
    {:noreply, assign(socket, msg_form: Map.merge(socket.assigns.msg_form, params), msg_errors: Udo.AppVersion.errors(params))}
  end

  def handle_event("msg_save", %{"msg" => params}, socket) do
    case Udo.AppVersion.update(params) do
      {:ok, settings} ->
        Logger.info("[app-version] messages saved by #{user_label(socket.assigns[:current_user])}")
        {:noreply, socket |> assign(mv_settings: settings, msg_form: settings, msg_errors: %{}) |> put_flash(:info, "Update message saved.")}

      {:error, errors} ->
        {:noreply, assign(socket, msg_form: Map.merge(socket.assigns.msg_form, params), msg_errors: errors)}
    end
  end

  defp card_title(id), do: @card_titles[id]

  # Search bar: case-insensitive match on the card title (and description for SUS-this cards).
  defp card_matches?(id, search) do
    case String.trim(search) do
      "" ->
        true

      q ->
        sus = @sus_by_id[id]
        text = if sus, do: sus.title <> " " <> sus.description, else: card_title(id)
        String.contains?(String.downcase(text), String.downcase(q))
    end
  end

  # Saved ids that still exist, then any card not in the saved list (e.g. a new one).
  defp ordered(saved, defaults) when is_list(saved) do
    saved = Enum.filter(Enum.uniq(saved), &(&1 in defaults))
    saved ++ (defaults -- saved)
  end

  # Page load: cards added since the order was saved go in their default spot
  # (right after the card before them in @card_ids), not at the very end.
  defp with_new_cards(saved, defaults) when is_list(saved) do
    saved = Enum.filter(Enum.uniq(saved), &(&1 in defaults))

    defaults
    |> Enum.with_index()
    |> Enum.reduce(saved, fn {id, i}, acc ->
      if id in acc do
        acc
      else
        prev = defaults |> Enum.take(i) |> Enum.reverse() |> Enum.find(&(&1 in acc))
        List.insert_at(acc, if(prev, do: Enum.find_index(acc, &(&1 == prev)) + 1, else: 0), id)
      end
    end)
  end

  defp with_new_cards(_saved, defaults), do: defaults

  defp save_min_versions(socket, params) do
    case Udo.AppVersion.update(params) do
      {:ok, settings} ->
        Logger.info("[app-version] min versions saved by #{user_label(socket.assigns[:current_user])}: " <>
          Enum.map_join(Udo.AppVersion.apps(), " ", &"#{&1}=#{settings["#{&1}_min_version"]}"))

        {:noreply,
         socket
         |> assign(mv_settings: settings, mv_form: settings, mv_errors: %{}, mv_confirm: nil)
         |> put_flash(:info, "Min versions saved.")}

      {:error, errors} ->
        {:noreply, assign(socket, mv_errors: errors, mv_confirm: nil)}
    end
  end

  # Apps whose min goes up: how many recent launches would be blocked, and whether
  # anyone has launched the new min yet (if not, it may not be in the store).
  defp min_raises(params, settings) do
    for app <- Udo.AppVersion.apps(),
        new = String.trim(params["#{app}_min_version"] || ""),
        new != "",
        old = settings["#{app}_min_version"],
        Udo.AppVersion.compare(new, old) == :gt do
      %{
        app: app,
        from: old,
        to: new,
        below: Udo.AppVersion.opens_below(app, new),
        never_seen: not Udo.AppVersion.seen_at_least?(app, new)
      }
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

  defp push_summary(%{total: 0}), do: "No providers are logged into #{Udo.SiteVariables.company_name()} Pro right now."

  defp push_summary(r) do
    "Sent to #{r.sent} of #{r.total} devices (#{r.ios} iOS, #{r.android} Android)" <>
      if(r.failed > 0, do: ", #{r.failed} failed", else: "") <>
      if(r.skipped > 0, do: ", #{r.skipped} skipped (push keys not configured)", else: "") <>
      "."
  end

  defp tax_waiting_text(tax) do
    [tax.final_tax > 0 && "#{tax.final_tax} order(s) can't be charged: Stripe Tax didn't answer#{if tax.since, do: " (since #{tax.since})"}.",
     tax.fix_address > 0 && "#{tax.fix_address} order(s) need a tax address."]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <%!-- Tax: each banner names its own reason (Udo.Payments.Tax.admin_summary/0). --%>
      <.link
        :if={@tax.paused}
        id="checkout-paused-banner"
        navigate={~p"/a/sitesettings"}
        class="block mb-3 rounded-xl bg-red-700 px-4 py-3 text-sm font-semibold text-white hover:bg-red-800"
      >
        Checkout is paused since {@tax.paused["at"]}. No new orders; picked orders wait to be charged. Turn it back on →
      </.link>
      <.link
        :if={@tax.day5_stopped}
        id="day5-stopped-banner"
        navigate={~p"/a/sitesettings"}
        class="block mb-3 rounded-xl bg-red-700 px-4 py-3 text-sm font-semibold text-white hover:bg-red-800"
      >
        Day-5 charges stopped since {@tax.day5_stopped["at"]}. Orders near the end of their card hold won't be charged →
      </.link>
      <.link
        :if={@tax.final_tax + @tax.fix_address > 0}
        id="tax-pending-banner"
        navigate={~p"/a/orders"}
        class="block mb-3 rounded-xl bg-red-600 px-4 py-3 text-sm font-semibold text-white hover:bg-red-700"
      >
        {tax_waiting_text(@tax)} Oldest card hold: {@tax.days_left} day(s) left. Open orders →
      </.link>
      <.link
        :if={@tax.failed > 0}
        id="tax-failed-banner"
        navigate={~p"/a/orders"}
        class="block mb-3 rounded-xl bg-red-600 px-4 py-3 text-sm font-semibold text-white hover:bg-red-700"
      >
        {@tax.failed} order(s): tax not recorded or reversed with Stripe. Fix them in the Stripe Dashboard →
      </.link>
      <.link
        :if={@tax.review > 0}
        id="tax-review-banner"
        navigate={~p"/a/orders"}
        class="block mb-6 rounded-xl bg-amber-500 px-4 py-3 text-sm font-semibold text-white hover:bg-amber-600"
      >
        {@tax.review} order(s) charged with the checkout tax on day 5: review them →
      </.link>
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
        <p class="text-sm text-gray-500 mt-1">Click a card to see more details. Drag a card to move it.</p>
        <form id="card-search" phx-change="search_cards" phx-submit="search_cards" class="mt-4">
          <input
            type="search"
            name="q"
            value={@search}
            phx-debounce="150"
            placeholder="Search cards…"
            autocomplete="off"
            class="w-full sm:max-w-sm rounded-xl border border-gray-200 bg-white px-4 py-2 text-sm text-gray-900 focus:border-orange-400 focus:ring-2 focus:ring-orange-200 focus:outline-none"
          />
        </form>
      </div>

      <p :if={!Enum.any?(@card_order, &card_matches?(&1, @search))} id="no-cards" class="text-sm text-gray-500">
        No cards match "{@search}".
      </p>

      <div id="admin-cards" phx-hook=".SortableCards" class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6 items-start">
        <div
          :for={id <- @card_order}
          id={"dash-" <> id}
          data-id={id}
          class={["cursor-move", !card_matches?(id, @search) && "hidden", id == "min-version" && @expanded_id == id && "sm:col-span-2 lg:col-span-3"]}
        >
          <.dashboard_card {assigns} id={id} />
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".SortableCards">
      // Plain browser drag-and-drop. Each child of the grid is a card with data-id.
      // After a drop, the new order is sent to the server, which saves it for everyone.
      export default {
        mounted() {
          let dragged = null

          // Only drag when the press isn't on a form field, button or link.
          this.el.addEventListener("pointerdown", e => {
            const card = e.target.closest("[data-id]")
            if (card) card.draggable = !e.target.closest("input, textarea, select, button, a")
          })

          this.el.addEventListener("dragstart", e => {
            dragged = e.target.closest("[data-id]")
            if (!dragged) return
            e.dataTransfer.effectAllowed = "move"
            dragged.classList.add("opacity-40")
          })

          this.el.addEventListener("dragover", e => {
            if (!dragged) return
            e.preventDefault()
            const over = e.target.closest("[data-id]")
            if (!over || over === dragged || over.parentElement !== this.el) return
            const box = over.getBoundingClientRect()
            const after = e.clientY > box.top + box.height / 2 || e.clientX > box.left + box.width / 2
            over.parentElement.insertBefore(dragged, after ? over.nextSibling : over)
          })

          this.el.addEventListener("drop", e => e.preventDefault())

          this.el.addEventListener("dragend", () => {
            if (!dragged) return
            dragged.classList.remove("opacity-40")
            dragged.draggable = false
            dragged = null
            const ids = [...this.el.children].map(c => c.dataset.id)
            this.pushEvent("reorder_cards", {ids})
          })
        }
      }
    </script>
    """
  end

  # Picks the card component for an id in @card_order (our cards or a SUS-this one).
  defp dashboard_card(%{id: id} = assigns) do
    case id do
      "orders" -> ~H"<.orders_card expanded_id={@expanded_id} />"
      "notify-providers" ->
        ~H"""
        <.notify_providers_card expanded_id={@expanded_id} text={@notification_text} sending={@sending} sent={@sent_notifications} />
        """
      "min-version" ->
        ~H"""
        <.min_version_card
          expanded_id={@expanded_id}
          settings={@mv_settings}
          seen={@mv_seen}
          form={@mv_form}
          errors={@mv_errors}
          confirm={@mv_confirm}
          msg_form={@msg_form}
          msg_errors={@msg_errors}
        />
        """
      "active-users" -> ~H"<.active_users_card expanded_id={@expanded_id} />"
      "drivers" -> ~H"<.drivers_card expanded_id={@expanded_id} />"
      "stores" -> ~H"<.stores_card expanded_id={@expanded_id} />"
      "delivery-time" -> ~H"<.delivery_time_card expanded_id={@expanded_id} />"
      "reviews" -> ~H"<.reviews_card expanded_id={@expanded_id} />"
      "refunds" -> ~H"<.refunds_card expanded_id={@expanded_id} />"
      "support" -> ~H"<.support_card expanded_id={@expanded_id} />"
      "promos" -> ~H"<.promos_card expanded_id={@expanded_id} />"
      "abandoned-carts" -> ~H"<.abandoned_carts_card expanded_id={@expanded_id} />"
      "zones" -> ~H"<.zones_card expanded_id={@expanded_id} />"
      "social-login" -> ~H"<.social_login_card expanded_id={@expanded_id} on={@social_login} />"
      # Was a SUS-this link card; keeps its id so saved card orders still place it.
      "sus-customer-service" -> ~H"<.customer_service_card expanded_id={@expanded_id} />"
      sus_id ->
        alert = if sus_id == "sus-leads" and assigns.open_leads > 0, do: "#{assigns.open_leads} open"
        assigns = assign(assigns, :sus, Map.put(@sus_by_id[sus_id], :alert, alert))
        ~H"<.link_card {@sus} />"
    end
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
    <.card id="orders" icon="📦" title={card_title("orders")} expanded_id={@expanded_id}>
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
    <.card id="notify-providers" icon="🔔" title={card_title("notify-providers")} expanded_id={@expanded_id}>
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

  attr :expanded_id, :string
  attr :settings, :map, required: true
  attr :seen, :map, required: true
  attr :form, :map, required: true
  attr :errors, :map, required: true
  attr :confirm, :list, default: nil
  attr :msg_form, :map, required: true
  attr :msg_errors, :map, required: true

  # Two forms with their own Save buttons, so editing the message can never change a min.
  defp min_version_card(assigns) do
    assigns = assign(assigns, labels: @app_labels, apps: Udo.AppVersion.apps())

    ~H"""
    <.card
      id="min-version"
      icon="⬆️"
      title={card_title("min-version")}
      expanded_id={@expanded_id}
    >
      <:summary>
        <p class="text-sm text-gray-600">
          {Enum.map_join(@apps, " · ", &"#{String.upcase(&1)} #{@settings["#{&1}_min_version"]}")}
        </p>
      </:summary>

      <p class="text-sm text-gray-500">
        Apps below the min version see a screen they can't close, with an "Update now" button.
        Raise a min only after the new build is in the store and most launches below are on it.
      </p>

      <%!-- Form A: min versions + store links --%>
      <form id="min-version-form" phx-submit="mv_save" class="space-y-3 pt-2">
        <h3 class="text-sm font-semibold text-gray-800">Min versions</h3>
        <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div :for={app <- @apps} class="rounded-xl bg-gray-50 p-3 space-y-2">
            <p class="text-sm font-semibold text-gray-700">{@labels[app]} ({String.upcase(app)})</p>
            <label class="block text-xs text-gray-500">
              Min version
              <input
                type="text"
                name={"mv[#{app}_min_version]"}
                value={@form["#{app}_min_version"]}
                placeholder="1.2.0"
                class="mt-1 w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
              />
            </label>
            <p class="text-[11px] text-gray-400">Type 0.0.0 to unblock everyone.</p>
            <p :if={@errors["#{app}_min_version"]} class="text-xs text-red-600">{@errors["#{app}_min_version"]}</p>
            <label class="block text-xs text-gray-500">
              Store link
              <input
                type="text"
                name={"mv[#{app}_store_url]"}
                value={@form["#{app}_store_url"]}
                placeholder="https://"
                class="mt-1 w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
              />
            </label>
            <p :if={@errors["#{app}_store_url"]} class="text-xs text-red-600">{@errors["#{app}_store_url"]}</p>
          </div>
        </div>

        <div :if={@confirm} id="min-version-confirm" class="rounded-xl border border-red-200 bg-red-50 p-4 space-y-2">
          <p class="text-sm font-semibold text-red-800">You are raising a min version. Are you sure?</p>
          <div :for={r <- @confirm} class="text-sm text-red-800">
            <p>
              {String.upcase(r.app)} min {r.from} → {r.to}.
              {r.below} launches in the last 30 days are below this and will be blocked.
            </p>
            <p :if={r.never_seen} class="font-semibold">
              No one has opened version {r.to} yet. Is it live in the store?
            </p>
          </div>
          <div class="flex gap-2 pt-1">
            <button type="button" phx-click="mv_confirm" class="px-4 py-2 rounded-lg bg-red-600 text-white text-sm font-semibold hover:bg-red-700">
              Yes, save
            </button>
            <button type="button" phx-click="mv_cancel" class="px-4 py-2 rounded-lg bg-white border border-gray-200 text-sm font-semibold text-gray-700">
              Cancel
            </button>
          </div>
        </div>

        <div :if={!@confirm} class="flex justify-end">
          <button type="submit" class="px-4 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600">
            Save min versions
          </button>
        </div>
      </form>

      <%!-- Form B: blocker screen text, with a live preview --%>
      <form id="update-message-form" phx-submit="msg_save" phx-change="msg_change" class="space-y-3 pt-6">
        <h3 class="text-sm font-semibold text-gray-800">Message</h3>
        <p class="text-xs text-gray-500">Write the message and save it before you raise a min.</p>
        <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div :for={{who, label} <- [{"customer", "Customers (IC + AC)"}, {"pro", "Pros (IP + AP)"}]} class="space-y-2">
            <p class="text-sm font-semibold text-gray-700">{label}</p>
            <label class="block text-xs text-gray-500">
              Title ({String.length(@msg_form["#{who}_update_title"] || "")}/{Udo.AppVersion.max_title()})
              <input
                type="text"
                name={"msg[#{who}_update_title]"}
                value={@msg_form["#{who}_update_title"]}
                class="mt-1 w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
              />
            </label>
            <p :if={@msg_errors["#{who}_update_title"]} class="text-xs text-red-600">{@msg_errors["#{who}_update_title"]}</p>
            <label class="block text-xs text-gray-500">
              Message ({String.length(@msg_form["#{who}_update_message"] || "")}/{Udo.AppVersion.max_message()})
              <textarea
                name={"msg[#{who}_update_message]"}
                rows="3"
                class="mt-1 w-full rounded-lg border border-gray-200 bg-white px-3 py-2 text-sm text-gray-900"
              >{@msg_form["#{who}_update_message"]}</textarea>
            </label>
            <p :if={@msg_errors["#{who}_update_message"]} class="text-xs text-red-600">{@msg_errors["#{who}_update_message"]}</p>

            <%!-- Preview of the blocker screen. Blank boxes show the default text, like the apps do. --%>
            <div id={"preview-#{who}"} class="mx-auto max-w-[240px] rounded-[28px] border-4 border-gray-800 bg-white px-4 py-8 text-center space-y-3">
              <div class="text-3xl">⬆️</div>
              <p class="font-bold text-gray-900">{preview_text(@msg_form["#{who}_update_title"], Udo.AppVersion.default_title())}</p>
              <p class="text-xs text-gray-600">{preview_text(@msg_form["#{who}_update_message"], Udo.AppVersion.default_message())}</p>
              <div class="rounded-lg bg-orange-500 py-2 text-xs font-semibold text-white">Update now</div>
            </div>
          </div>
        </div>
        <div class="flex justify-end">
          <button
            type="submit"
            disabled={@msg_errors != %{}}
            class="px-4 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600 disabled:opacity-40 disabled:cursor-not-allowed"
          >
            Save message
          </button>
        </div>
      </form>

      <%!-- Versions in use --%>
      <div class="space-y-3 pt-6">
        <h3 class="text-sm font-semibold text-gray-800">Versions in use</h3>
        <p class="text-xs text-gray-500">
          App launches per version. Only new app builds report their version. Old builds don't show here.
        </p>
        <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div :for={app <- @apps} id={"seen-#{app}"} class="rounded-xl bg-gray-50 p-3">
            <p class="text-sm font-semibold text-gray-700 mb-2">{@labels[app]} ({String.upcase(app)})</p>
            <p :if={@seen[app] == []} class="text-xs text-gray-400">No launches reported yet.</p>
            <table :if={@seen[app] != []} class="w-full text-sm">
              <thead>
                <tr class="text-left text-xs text-gray-400">
                  <th class="font-medium py-1">Version</th>
                  <th class="font-medium py-1">Launches</th>
                  <th class="font-medium py-1">Last seen</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{row, i} <- Enum.with_index(@seen[app])} class="border-t border-gray-100">
                  <td class={["py-1", i == 0 && "font-bold text-gray-900"]}>
                    {row.version}
                    <span
                      :if={Udo.AppVersion.blocked?(row.version, @settings["#{app}_min_version"])}
                      class="ml-1 rounded-full bg-red-100 px-2 py-0.5 text-[11px] font-semibold text-red-700"
                    >
                      will be blocked
                    </span>
                  </td>
                  <td class="py-1">{row.count}</td>
                  <td class="py-1 text-xs text-gray-500">{row.last_seen && Calendar.strftime(row.last_seen, "%b %d, %Y")}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </.card>
    """
  end

  defp preview_text(value, default) do
    case String.trim(value || "") do
      "" -> default
      text -> text
    end
  end

  defp active_users_card(assigns) do
    ~H"""
    <.card id="active-users" icon="🧑‍🤝‍🧑" title={card_title("active-users")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">1,942</p></:summary>
      <.rows items={["New signups: 87", "Returning: 1,855", "Churned: 12"]} />
      <p class="text-sm text-gray-600">Most active area: Washington, DC.</p>
    </.card>
    """
  end

  defp drivers_card(assigns) do
    ~H"""
    <.card id="drivers" icon="🛵" title={card_title("drivers")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">56</p></:summary>
      <.rows items={["On delivery: 38", "Idle: 18", "Avg rating: 4.8"]} />
      <p class="text-sm text-gray-600">3 drivers flagged for late deliveries.</p>
    </.card>
    """
  end

  defp stores_card(assigns) do
    ~H"""
    <.card id="stores" icon="🏬" title={card_title("stores")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">73</p></:summary>
      <.rows items={["Open now: 61", "Closed: 12", "Pending approval: 4"]} />
      <p class="text-sm text-gray-600">Newest store: Fresh Mart.</p>
    </.card>
    """
  end

  defp delivery_time_card(assigns) do
    ~H"""
    <.card id="delivery-time" icon="⏱️" title={card_title("delivery-time")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">32 min</p></:summary>
      <.rows items={["Standard: 38 min", "Priority: 24 min", "Scheduled: on time 96%"]} />
      <.bars />
    </.card>
    """
  end

  defp reviews_card(assigns) do
    ~H"""
    <.card id="reviews" icon="⭐" title={card_title("reviews")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">4.7</p></:summary>
      <.rows items={["5 stars: 812", "4 stars: 203", "1–3 stars: 41"]} />
      <p class="text-sm text-gray-600">Top complaint: missing items.</p>
    </.card>
    """
  end

  defp refunds_card(assigns) do
    ~H"""
    <.card id="refunds" icon="🔁" title={card_title("refunds")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">9</p></:summary>
      <.rows items={["Approved: 6", "Pending: 2", "Denied: 1"]} />
      <p class="text-sm text-gray-600">Total refunded: $214.50.</p>
    </.card>
    """
  end

  defp support_card(assigns) do
    ~H"""
    <.card id="support" icon="💬" title={card_title("support")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">34</p></:summary>
      <.rows items={["Open: 7", "Resolved: 27", "Avg response: 2 min"]} />
    </.card>
    """
  end

  # Open tickets per category, from /a/customerService (mock tickets for now).
  defp customer_service_card(assigns) do
    counts = UdoWeb.AdminCustomerServiceLive.open_by_category()
    assigns = assign(assigns, counts: counts, total: counts |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    ~H"""
    <.card id="sus-customer-service" icon="🛟" title="Customer Service" expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">{@total} open</p></:summary>
      <.rows items={Enum.map(@counts, fn {cat, n} -> "#{cat.icon} #{cat.title}: #{n}" end)} />
      <.link
        navigate={~p"/a/customerService"}
        class="inline-block text-sm font-semibold text-orange-600 hover:text-orange-700 hover:underline"
      >
        Open Customer Service →
      </.link>
    </.card>
    """
  end

  defp promos_card(assigns) do
    ~H"""
    <.card id="promos" icon="🏷️" title={card_title("promos")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">211</p></:summary>
      <.rows items={["WELCOME10: 120", "FREESHIP: 64", "FALL25: 27"]} />
      <p class="text-sm text-gray-600">FALL25 expires Oct 31.</p>
    </.card>
    """
  end

  defp abandoned_carts_card(assigns) do
    ~H"""
    <.card id="abandoned-carts" icon="🛒" title={card_title("abandoned-carts")} expanded_id={@expanded_id}>
      <:summary><p class="text-2xl font-bold text-gray-900">47</p></:summary>
      <.rows items={["Avg cart value: $42", "Recovered: 11", "Reminder emails sent: 36"]} />
    </.card>
    """
  end

  defp zones_card(assigns) do
    ~H"""
    <.card id="zones" icon="📍" title={card_title("zones")} expanded_id={@expanded_id}>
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
  attr :class, :any, default: nil
  slot :summary
  slot :inner_block, required: true

  # Only the header toggles the card, so inputs inside the body stay clickable.
  defp card(assigns) do
    assigns = assign(assigns, :expanded, assigns.expanded_id == assigns.id)

    ~H"""
    <div class={[
      "bg-white rounded-2xl border shadow-sm p-6 transition-all duration-300 hover:shadow-lg",
      @class,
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


  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :badge, :string, default: nil
  attr :alert, :string, default: nil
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
          <span :if={@alert} class="inline-block mt-2 ml-1 text-xs font-semibold text-white bg-red-600 px-2 py-1 rounded-full">
            {@alert}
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
