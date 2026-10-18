defmodule UdoWeb.AdminUsersLive do
  use UdoWeb, :live_view

  # /a/users — copy of the SUS-this page (SUS-this/src/routes/admin/users/+page.svelte).
  # Only calls existing code: Udo.Admin.AdminUsers.
  # Admins can't change their own roles or status, or delete themselves, from here.

  alias Udo.Admin.AdminUsers

  on_mount {UdoWeb.AdminLive, :require_admin}

  @page_size 50

  @statuses [
    {"active", "Active"},
    {"account_under_review", "Account Under Review"},
    {"deactivated", "Deactivated"}
  ]

  # Profile fields shown when a card is open (same list as the Svelte page).
  @detail_fields [
    name: "Display Name",
    gender: "Gender",
    date_of_birth: "Date of Birth",
    home_address: "Home Address",
    auth_provider: "Auth Provider",
    subscription: "Subscription",
    is_verified: "Verified",
    is_provider: "Provider",
    customer_rating: "Customer Rating",
    customer_reviews_count: "Reviews",
    referral_code: "Referral Code",
    referred_by: "Referred By",
    stripe_customer_id: "Stripe Customer ID",
    stripe_connected_acct_id: "Stripe Connect ID",
    service_profile_id: "Service Profile ID",
    supabase_id: "Supabase ID",
    currency: "Currency",
    time_zone: "Time Zone",
    language: "Language"
  ]

  @json_fields [
    preferences: "Preferences",
    privacy: "Privacy",
    notifications: "Notifications",
    current_location: "Current Location",
    rider_profile: "Rider Profile",
    provider_selected_services: "Provider Selected Services",
    client_selected_services: "Client Selected Services"
  ]

  @photo_sides [{"front", "Front"}, {"left", "Left Profile"}, {"right", "Right Profile"}]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Users · Admin",
       search: "",
       expanded_id: nil,
       draft_roles: [],
       addresses: %{},
       photos: nil
     )
     |> load_users(), layout: {UdoWeb.Layouts, :admin}}
  end

  # First page (or the next page when `append?`). Asks for one extra row to know if there's more.
  defp load_users(socket, append? \\ false) do
    offset = if append?, do: length(socket.assigns.users), else: 0
    opts = [limit: @page_size + 1, offset: offset]

    rows =
      case String.trim(socket.assigns.search) do
        "" -> AdminUsers.list_profiles(opts)
        q -> AdminUsers.search_profiles(q, opts)
      end
      |> Enum.map(fn {profile, phone} -> %{profile: profile, phone: phone} end)

    {page, extra} = Enum.split(rows, @page_size)
    users = if append?, do: socket.assigns.users ++ page, else: page

    assign(socket, users: users, has_more: extra != [])
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, socket |> assign(addresses: %{}, expanded_id: nil) |> load_users()}
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(search: q, expanded_id: nil) |> load_users()}
  end

  def handle_event("load_more", _params, socket), do: {:noreply, load_users(socket, true)}

  def handle_event("toggle", %{"id" => id}, socket) do
    if socket.assigns.expanded_id == id do
      {:noreply, assign(socket, expanded_id: nil)}
    else
      case find_user(socket, id) do
        nil ->
          {:noreply, socket}

        row ->
          {:noreply,
           socket
           |> assign(expanded_id: id, draft_roles: draft_roles(row.profile))
           |> load_addresses(id)}
      end
    end
  end

  def handle_event("toggle_role", %{"role" => role}, socket) do
    draft = socket.assigns.draft_roles

    draft =
      cond do
        role not in AdminUsers.allowed_roles() -> draft
        role in draft and length(draft) == 1 -> draft
        role in draft -> List.delete(draft, role)
        true -> draft ++ [role]
      end

    {:noreply, assign(socket, draft_roles: draft)}
  end

  def handle_event("save_roles", %{"id" => id}, socket) do
    with :ok <- not_self(socket, id),
         {:ok, profile} <- AdminUsers.update_roles(id, socket.assigns.draft_roles) do
      {:noreply,
       socket
       |> put_profile(profile)
       |> assign(draft_roles: draft_roles(profile))
       |> put_flash(:info, "Roles saved")}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
    end
  end

  def handle_event("set_status", %{"id" => id, "status" => status}, socket) do
    with :ok <- not_self(socket, id),
         {:ok, profile} <- AdminUsers.update_status(id, status) do
      {:noreply, socket |> put_profile(profile) |> put_flash(:info, "Account status updated")}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with :ok <- not_self(socket, id),
         :ok <- AdminUsers.delete_user(id) do
      {:noreply,
       socket
       |> update(:users, fn rows -> Enum.reject(rows, &(&1.profile.id == id)) end)
       |> assign(expanded_id: nil)
       |> put_flash(:info, "User deleted")}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
    end
  end

  def handle_event("open_photo", %{"id" => id, "index" => index}, socket) do
    case find_user(socket, id) do
      nil ->
        {:noreply, socket}

      row ->
        {:noreply, assign(socket, photos: %{list: photos(row.profile), index: String.to_integer(index)})}
    end
  end

  def handle_event("close_photo", _params, socket), do: {:noreply, assign(socket, photos: nil)}
  def handle_event("photo_step", %{"step" => step}, socket), do: {:noreply, step_photo(socket, step)}

  def handle_event("photo_key", %{"key" => "Escape"}, socket), do: {:noreply, assign(socket, photos: nil)}
  def handle_event("photo_key", %{"key" => "ArrowLeft"}, socket), do: {:noreply, step_photo(socket, "-1")}
  def handle_event("photo_key", %{"key" => "ArrowRight"}, socket), do: {:noreply, step_photo(socket, "1")}
  def handle_event("photo_key", _params, socket), do: {:noreply, socket}

  defp step_photo(%{assigns: %{photos: nil}} = socket, _step), do: socket

  defp step_photo(socket, step) do
    %{list: list, index: i} = socket.assigns.photos
    i = (i + String.to_integer(step)) |> max(0) |> min(length(list) - 1)
    assign(socket, photos: %{list: list, index: i})
  end

  # The server-side guard: the page also disables these buttons on your own card.
  defp not_self(socket, id) do
    if socket.assigns.current_user.id == id, do: {:error, :self}, else: :ok
  end

  defp find_user(socket, id), do: Enum.find(socket.assigns.users, &(&1.profile.id == id))

  # Swap in the saved profile so the card shows the new roles/status right away. The saved
  # profile has no ID photos (not loaded by default), so the row keeps its own.
  defp put_profile(socket, profile) do
    update(socket, :users, fn rows ->
      Enum.map(rows, fn
        %{profile: %{id: id} = old} = row when id == profile.id ->
          %{row | profile: %{profile | verification_photos: old.verification_photos}}

        row -> row
      end)
    end)
  end

  defp load_addresses(socket, id) do
    if Map.has_key?(socket.assigns.addresses, id) do
      socket
    else
      addresses =
        case AdminUsers.list_addresses(id) do
          {:ok, list} -> list
          {:error, _} -> []
        end

      update(socket, :addresses, &Map.put(&1, id, addresses))
    end
  end

  defp error_text(:self), do: "You can't change your own roles or status, or delete yourself, here."
  defp error_text(:not_found), do: "User not found"
  defp error_text(:invalid_roles), do: "Pick at least one valid role"
  defp error_text(:invalid_status), do: "Unknown account status"

  defp error_text(:has_linked_data),
    do: "This user has orders or messages, so they can't be deleted. Deactivate them instead."

  defp error_text(%Ecto.Changeset{} = cs), do: inspect(cs.errors)
  defp error_text(reason) when is_binary(reason), do: reason
  defp error_text(reason), do: inspect(reason)

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center gap-4 mb-6">
        <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <div>
          <h1 class="text-xl font-bold text-gray-900">Users</h1>
          <p class="text-sm text-gray-500">View and manage all registered users</p>
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-4 mb-6">
        <div class="bg-gray-50 border border-gray-200 rounded-full px-3 py-1 text-xs font-semibold">
          👥 {length(@users)}{if @has_more, do: "+"} Users
        </div>
        <div class="flex-1"></div>
        <form phx-change="search" phx-submit="search" class="relative">
          <svg
            class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400"
            fill="none"
            stroke="currentColor"
            viewBox="0 0 24 24"
          >
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
          </svg>
          <input
            type="text"
            name="q"
            value={@search}
            phx-debounce="300"
            autocomplete="off"
            placeholder="Search by name, email, phone..."
            class="pl-10 pr-4 py-2 border border-gray-300 rounded-lg text-sm w-72 max-w-full focus:outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100"
          />
        </form>
        <button
          phx-click="refresh"
          class="bg-orange-500 hover:bg-orange-600 text-white px-4 py-2 rounded-lg text-sm font-medium transition flex items-center gap-2"
        >
          <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
            />
          </svg>
          Refresh
        </button>
      </div>

      <div :if={@users == []} class="text-center py-16">
        <div class="text-5xl mb-4">🔍</div>
        <p class="text-gray-700 font-semibold mb-2">No users found</p>
        <p class="text-sm text-gray-500">Try adjusting your search query.</p>
      </div>

      <div class="space-y-3">
        <.user_card
          :for={row <- @users}
          row={row}
          expanded={@expanded_id == row.profile.id}
          self={row.profile.id == @current_user.id}
          draft_roles={@draft_roles}
          addresses={@addresses[row.profile.id]}
        />
      </div>

      <div :if={@has_more} class="text-center mt-6">
        <button
          phx-click="load_more"
          class="px-5 py-2 rounded-lg border border-gray-300 text-sm font-medium text-gray-700 hover:bg-gray-50"
        >
          Load more
        </button>
      </div>

      <.photo_modal :if={@photos} photos={@photos} />

      <footer class="text-center text-xs text-gray-400 py-6 mt-8 border-t border-gray-100">
        {Udo.SiteVariables.company_name()} Admin · Users
      </footer>
    </div>
    """
  end

  attr :row, :map, required: true
  attr :expanded, :boolean, default: false
  attr :self, :boolean, default: false
  attr :draft_roles, :list, default: []
  attr :addresses, :list, default: nil

  defp user_card(assigns) do
    p = assigns.row.profile

    assigns =
      assign(assigns,
        p: p,
        detail_fields: @detail_fields,
        json_fields: Enum.filter(@json_fields, fn {key, _} -> Map.get(p, key) not in [nil, %{}] end),
        statuses: @statuses,
        allowed_roles: AdminUsers.allowed_roles(),
        photos: photos(p)
      )

    ~H"""
    <div class={[
      "bg-white rounded-xl p-5 border transition-all hover:shadow-md",
      if(@expanded, do: "border-orange-500 shadow-lg", else: "border-gray-200")
    ]}>
      <div phx-click="toggle" phx-value-id={@p.id} class="flex items-center gap-4 cursor-pointer">
        <div class="w-12 h-12 bg-blue-100 rounded-xl flex items-center justify-center flex-shrink-0 overflow-hidden">
          <img :if={avatar(@p)} src={avatar(@p)} alt="" class="w-full h-full object-cover" />
          <span :if={!avatar(@p)} class="text-lg font-bold text-blue-600">{initials(@p)}</span>
        </div>
        <div class="flex-1 min-w-0">
          <div class="flex items-center gap-2 flex-wrap">
            <h3 class="font-semibold text-gray-900 truncate">{display_name(@p)}</h3>
            <span :if={@self} class="text-xs font-medium px-2 py-0.5 rounded-full bg-gray-900 text-white">You</span>
            <span
              :for={r <- roles(@p)}
              class={["text-xs font-medium px-2 py-0.5 rounded-full capitalize", role_color(r)]}
            >
              {r}
            </span>
            <span
              :if={@p.account_status}
              class={["text-xs font-medium px-2 py-0.5 rounded-full", status_badge(@p.account_status)]}
            >
              {status_label(@p.account_status)}
            </span>
          </div>
          <div class="flex items-center gap-4 mt-1 flex-wrap">
            <span :if={@p.email} class="text-sm text-gray-500 truncate">✉️ {@p.email}</span>
            <span :if={@row.phone} class="text-sm text-green-700 font-medium">📱 {@row.phone}</span>
            <span :if={@p.created_at} class="text-xs text-gray-400">Joined {format_date(@p.created_at)}</span>
          </div>
        </div>
        <svg
          class={["w-5 h-5 text-gray-400 flex-shrink-0 transition-transform", @expanded && "rotate-180"]}
          fill="none"
          stroke="currentColor"
          viewBox="0 0 24 24"
        >
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
        </svg>
      </div>

      <div :if={@expanded}>
        <div class="border-t border-gray-100 mt-4 pt-4">
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-3 text-sm">
            <.field label="User ID" value={@p.id} mono />
            <.field label="Role" value={@p.role} />
            <.field label="Email" value={@p.email} />
            <.field label="Phone" value={@row.phone} />
            <.field label="First Name" value={@p.first_name} />
            <.field label="Last Name" value={@p.last_name} />
            <.field :for={{key, label} <- @detail_fields} label={label} value={Map.get(@p, key)} />
            <.field label="Created" value={format_date(@p.created_at)} />
            <.field label="Updated" value={format_date(@p.updated_at)} />
          </div>
          <div :if={@json_fields != []} class="mt-4 space-y-2">
            <details :for={{key, label} <- @json_fields} class="bg-gray-50 border border-gray-200 rounded-lg">
              <summary class="cursor-pointer px-3 py-2 text-xs font-medium text-gray-600">{label}</summary>
              <pre class="px-3 pb-3 text-xs text-gray-700 whitespace-pre-wrap break-all">{Jason.encode!(Map.get(@p, key), pretty: true)}</pre>
            </details>
          </div>
        </div>

        <div :if={@self} class="border-t border-gray-100 mt-4 pt-4">
          <p class="text-xs text-gray-500 bg-gray-50 rounded-lg px-3 py-2">
            This is your own account. You can't change your own roles or status, or delete yourself, from this page.
          </p>
        </div>

        <div :if={!@self} class="border-t border-gray-100 mt-4 pt-4">
          <p class="text-xs font-medium text-gray-400 mb-2">Roles</p>
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-2">
            <.role_box
              :for={role <- @allowed_roles}
              role={role}
              checked={role in @draft_roles}
              last={@draft_roles == [role]}
            />
          </div>
          <div class="mt-3 flex justify-end">
            <button
              phx-click="save_roles"
              phx-value-id={@p.id}
              phx-disable-with="Saving"
              class="min-w-[80px] px-3 py-1 rounded-lg text-xs font-medium bg-emerald-600 hover:bg-emerald-700 text-white transition active:scale-95"
            >
              Save Roles
            </button>
          </div>
        </div>

        <div class="border-t border-gray-100 mt-4 pt-4">
          <div class="flex items-center justify-between mb-3">
            <p class="text-xs font-medium text-gray-400">📍 Saved Addresses</p>
            <span class="text-xs text-gray-500">{length(@addresses || [])} total</span>
          </div>
          <div :if={(@addresses || []) == []} class="text-center py-4 text-sm text-gray-500 bg-gray-50 rounded-lg">
            No saved addresses
          </div>
          <details :if={(@addresses || []) != []} class="bg-gray-50 border border-gray-200 rounded-lg">
            <summary class="cursor-pointer px-3 py-2 text-xs font-medium text-gray-600">
              Show addresses ({length(@addresses)})
            </summary>
            <div class="space-y-2 px-3 pb-3">
              <.address_row :for={a <- @addresses} a={a} />
            </div>
          </details>
        </div>

        <div class="border-t border-gray-100 mt-4 pt-4">
          <p class="text-xs font-medium text-black mb-3">📸 Verification Photos</p>
          <p :if={@photos == []} class="text-xs text-gray-400">No photos</p>
          <div class="grid grid-cols-3 gap-3">
            <div
              :for={{{label, src}, i} <- Enum.with_index(@photos)}
              phx-click="open_photo"
              phx-value-id={@p.id}
              phx-value-index={i}
              class="cursor-pointer hover:opacity-80 transition-opacity"
            >
              <p class="text-xs text-gray-500 mb-1">{label}</p>
              <img src={src} alt={label} class="w-full h-24 object-contain rounded-lg border border-gray-200" loading="lazy" />
            </div>
          </div>
        </div>

        <div :if={!@self} class="border-t border-gray-100 mt-4 pt-4">
          <p class="text-xs font-medium text-black mb-2">Account Status</p>
          <div class="inline-flex flex-wrap rounded-lg border border-gray-200 bg-gray-50 p-1">
            <button
              :for={{id, label} <- @statuses}
              type="button"
              phx-click="set_status"
              phx-value-id={@p.id}
              phx-value-status={id}
              class={[
                "px-3 py-1.5 text-xs font-medium rounded-md transition-colors",
                if(@p.account_status == id, do: status_button(id), else: "text-gray-500 hover:text-gray-700")
              ]}
            >
              {label}
            </button>
          </div>
        </div>

        <div :if={!@self} class="border-t border-gray-100 mt-4 pt-4 flex items-center justify-between">
          <div>
            <p class="text-xs font-semibold text-red-700">⚠️ Delete User</p>
            <p class="text-xs text-red-500 mt-0.5">Permanently removes all user data</p>
          </div>
          <button
            phx-click="delete"
            phx-value-id={@p.id}
            phx-disable-with="…"
            data-confirm={"Are you sure you want to delete #{display_name(@p)}? This will permanently remove all user data including addresses. This action cannot be undone."}
            aria-label="Delete user"
            class="bg-red-600 hover:bg-red-700 text-white p-2 rounded-lg transition flex items-center justify-center"
          >
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16"
              />
            </svg>
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr :role, :string, required: true
  attr :checked, :boolean, default: false
  attr :last, :boolean, default: false

  defp role_box(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="toggle_role"
      phx-value-role={@role}
      disabled={@last}
      data-confirm={@role == "admin" && @checked && "Remove admin role from this user?"}
      class={[
        "flex items-center gap-2 px-3 py-2 rounded-lg border transition text-left",
        if(@checked, do: "border-orange-300 bg-orange-50", else: "border-gray-200 bg-white"),
        @last && "opacity-50 cursor-not-allowed"
      ]}
    >
      <input type="checkbox" checked={@checked} tabindex="-1" class="w-4 h-4 accent-orange-500 pointer-events-none" />
      <span class="text-sm capitalize text-gray-800">{@role}</span>
    </button>
    """
  end

  attr :a, :map, required: true

  defp address_row(assigns) do
    ~H"""
    <div class={[
      "p-2.5 rounded-lg border",
      if(@a.is_default, do: "bg-orange-50 border-orange-300", else: "bg-white border-gray-200")
    ]}>
      <div class="flex items-start gap-3">
        <div class="flex-1 min-w-0">
          <div class="flex items-center gap-2 flex-wrap mb-0.5">
            <span :if={@a.is_default} class="text-xs font-semibold px-2 py-0.5 rounded-full bg-orange-100 text-orange-700">
              🏠 Default
            </span>
            <span
              :if={@a.label not in [nil, "", "none"]}
              class="text-xs font-medium px-2 py-0.5 rounded-full bg-blue-100 text-blue-700 uppercase"
            >
              {@a.label}
            </span>
          </div>
          <div class="flex items-center gap-2 flex-wrap text-sm">
            <span class="font-medium text-gray-900 truncate">{@a.display}</span>
            <span :if={@a.unit_number} class="text-gray-600">· Unit {@a.unit_number}</span>
          </div>
          <div :if={@a.inserted_at} class="text-[10px] text-gray-400 mt-0.5">
            Created: {format_date(@a.inserted_at)}
          </div>
        </div>
        <div class="flex-shrink-0 flex flex-col items-end gap-0.5 text-right">
          <span :if={@a.gate_code} class="text-xs text-gray-500">🔐 {@a.gate_code}</span>
          <span :if={@a.delivery_preference} class="text-xs text-gray-500">
            📦 {String.replace(@a.delivery_preference, "_", " ")}
          </span>
          <span :if={@a.latitude && @a.longitude} class="text-xs text-gray-400">
            🌍 {Float.round(@a.latitude / 1, 4)}, {Float.round(@a.longitude / 1, 4)}
          </span>
          <span :if={@a.is_gifting} class="text-xs text-gray-500">🎁 Gifting</span>
          <span :if={@a.instructions} class="text-xs text-gray-500 truncate max-w-[160px]" title={@a.instructions}>
            📝 {@a.instructions}
          </span>
          <span :if={@a.address_type} class="text-xs text-gray-500 capitalize">{@a.address_type}</span>
        </div>
      </div>
    </div>
    """
  end

  attr :photos, :map, required: true

  defp photo_modal(assigns) do
    {label, src} = Enum.at(assigns.photos.list, assigns.photos.index)
    assigns = assign(assigns, label: label, src: src, count: length(assigns.photos.list))

    ~H"""
    <div
      class="fixed inset-0 z-[110] flex items-center justify-center bg-black/80"
      phx-window-keydown="photo_key"
    >
      <div class="relative flex flex-col items-center max-w-[90vw] max-h-[90vh]" phx-click-away="close_photo">
        <button phx-click="close_photo" class="absolute -top-10 right-0 text-white/70 hover:text-white text-2xl transition">
          ✕
        </button>
        <button
          :if={@count > 1}
          phx-click="photo_step"
          phx-value-step="-1"
          class="absolute left-4 top-1/2 -translate-y-1/2 text-white/70 hover:text-white text-4xl transition p-2 -ml-6"
        >
          ‹
        </button>
        <button
          :if={@count > 1}
          phx-click="photo_step"
          phx-value-step="1"
          class="absolute right-4 top-1/2 -translate-y-1/2 text-white/70 hover:text-white text-4xl transition p-2 -mr-6"
        >
          ›
        </button>
        <img src={@src} alt={@label} class="max-w-full max-h-[85vh] object-contain rounded-lg" />
        <p class="text-white/80 text-sm mt-3 font-medium">{@label}</p>
        <p class="text-white/50 text-xs mt-1">{@photos.index + 1} / {@count}</p>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, default: nil
  attr :mono, :boolean, default: false

  defp field(assigns) do
    ~H"""
    <div>
      <p class="text-xs font-medium text-gray-400">{@label}</p>
      <p :if={@mono} class="font-mono text-xs text-gray-600 bg-gray-50 px-2 py-1 rounded mt-1 break-all">
        {format_value(@value)}
      </p>
      <p :if={!@mono} class="text-gray-700 mt-1 break-all">{format_value(@value)}</p>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Small helpers (same rules as the Svelte page)
  # ---------------------------------------------------------------------------

  defp roles(p) do
    cond do
      is_list(p.roles) and p.roles != [] -> p.roles
      p.role -> [p.role]
      true -> ["user"]
    end
  end

  # Checkbox state when a card opens: only roles this page can set, never empty.
  defp draft_roles(p) do
    allowed = AdminUsers.allowed_roles()

    case p |> roles() |> Enum.map(&String.downcase/1) |> Enum.filter(&(&1 in allowed)) |> Enum.uniq() do
      [] -> ["user"]
      list -> list
    end
  end

  defp photos(p) do
    vp = p.verification_photos || %{}

    Enum.flat_map(@photo_sides, fn {key, label} ->
      case vp[key] || vp[String.to_atom(key)] do
        src when is_binary(src) and src != "" -> [{label, src}]
        _ -> []
      end
    end)
  end

  defp display_name(p) do
    case Enum.reject([p.first_name, p.last_name], &(&1 in [nil, ""])) do
      [] -> p.email || "Unknown User"
      parts -> Enum.join(parts, " ")
    end
  end

  defp initials(p) do
    case Enum.reject([p.first_name, p.last_name], &(&1 in [nil, ""])) do
      [] -> String.upcase(String.first(p.email || "?"))
      parts -> parts |> Enum.map(&String.first/1) |> Enum.join() |> String.upcase()
    end
  end

  defp avatar(p), do: p.profile_image_url || p.picture

  defp format_value(v) when v in [nil, ""], do: "—"
  defp format_value(true), do: "Yes"
  defp format_value(false), do: "No"
  defp format_value(v), do: to_string(v)

  defp format_date(nil), do: "—"
  defp format_date(dt), do: Calendar.strftime(dt, "%b %-d, %Y")

  defp role_color(role) do
    case String.downcase(role) do
      r when r in ["user", "customer"] -> "bg-blue-50 text-blue-700"
      "driver" -> "bg-green-50 text-green-700"
      "provider" -> "bg-purple-50 text-purple-700"
      "restaurant-owner" -> "bg-teal-50 text-teal-700"
      "admin" -> "bg-orange-50 text-orange-700"
      "tester" -> "bg-pink-50 text-pink-700"
      _ -> "bg-gray-50 text-gray-700"
    end
  end

  defp status_label("active"), do: "Active"
  defp status_label("account_under_review"), do: "Under Review"
  defp status_label("deactivated"), do: "Deactivated"
  defp status_label(other), do: other

  defp status_badge("active"), do: "bg-green-100 text-green-700"
  defp status_badge("account_under_review"), do: "bg-amber-100 text-amber-700"
  defp status_badge("deactivated"), do: "bg-red-100 text-red-700"
  defp status_badge(_), do: "bg-gray-100 text-gray-700"

  defp status_button("active"), do: "bg-green-500 text-white"
  defp status_button("account_under_review"), do: "bg-amber-500 text-white"
  defp status_button(_), do: "bg-red-500 text-white"
end
