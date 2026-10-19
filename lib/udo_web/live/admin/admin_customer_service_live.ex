defmodule UdoWeb.AdminCustomerServiceLive do
  use UdoWeb, :live_view

  # /a/customerService — copy of the SUS-this page (SUS-this/src/routes/customerService/+page.svelte
  # and SUS-this/src/lib/customerService/*). Mock tickets for now (SUS-this/src/lib/customerServiceData.ts).
  # Closed tickets and chats live only in this page's memory: a reload starts fresh.

  on_mount {UdoWeb.AdminLive, :require_admin}

  @tickets [
    %{
      id: "TK-9928",
      category: "missing-items",
      status: "urgent",
      status_label: "URGENT",
      minutes_ago: 28,
      category_icon: "🍕",
      issue: ~s|Missing Item (Customer says "No Drink")|,
      customer: %{name: "Martha", rating: 4.8},
      merchant: %{name: "Joe's Burgers", tier: "Elite 15%"},
      driver: %{name: "Carlos", lang: "🇲🇽 ES"},
      stage: "delivered",
      last_seen: "📍 Delivered 4 mins ago.",
      items: "2x Deluxe Burger, 1x Large Coke (Reported Missing)",
      total_value: 45.5,
      udo_saved: 12.4,
      actions: [
        {"Refund $3.00", "blue"},
        {"Send Courier with Drink", "orange"},
        {"Call Merchant", "gray"}
      ]
    },
    %{
      id: "TK-4021",
      category: "not-delivered",
      status: "urgent",
      status_label: "URGENT",
      minutes_ago: 52,
      category_icon: "🚗",
      issue: "Driver marked delivered but customer never received food",
      customer: %{name: "Aisha", rating: 4.9},
      merchant: %{name: "Tasty Kabob", tier: "Elite 15%"},
      driver: %{name: "Jose", lang: "🇲🇽 ES"},
      stage: "in-transit",
      last_seen: "📍 Driver is 1.2 miles from drop-off.",
      items: "3x Chicken Kabob Plate, 1x Hummus, 2x Soda",
      total_value: 67.8,
      udo_saved: 18.3,
      actions: [
        {"Call Driver", "orange"},
        {"Call Customer", "blue"},
        {"Full Refund $67.80", "red"}
      ]
    },
    %{
      id: "TK-5510",
      category: "safety",
      status: "critical",
      status_label: "CRITICAL",
      minutes_ago: 8,
      category_icon: "🚨",
      issue: "Customer reports driver was driving erratically and felt unsafe",
      customer: %{name: "David", rating: 5.0},
      merchant: %{name: "Pizza Roma", tier: "Standard"},
      driver: %{name: "Mike", lang: "🇺🇸 EN"},
      stage: "in-transit",
      last_seen: "📍 Driver pulled over on I-95 near exit 12.",
      items: "1x Large Pepperoni Pizza, 1x Garlic Knots",
      total_value: 32.0,
      udo_saved: 8.5,
      actions: [
        {"Escalate to Safety Team", "red"},
        {"Call Customer", "blue"},
        {"Call Driver", "orange"},
        {"Full Refund $32.00", "red"}
      ]
    },
    %{
      id: "TK-3307",
      category: "restaurant-closed",
      status: "in-progress",
      status_label: "IN PROGRESS",
      minutes_ago: 35,
      category_icon: "🏪",
      issue: "Driver arrived but restaurant is closed. Waited 15 mins.",
      customer: %{name: "Lisa", rating: 4.7},
      merchant: %{name: "Dragon Wok", tier: "Standard"},
      driver: %{name: "Ana", lang: "🇧🇷 PT"},
      stage: "preparing",
      last_seen: "📍 Driver has been at Restaurant for 15 mins.",
      items: "2x General Tso Chicken, 1x Fried Rice, 1x Spring Rolls",
      total_value: 52.2,
      udo_saved: 14.1,
      actions: [
        {"Call Merchant", "orange"},
        {"Reassign Driver", "blue"},
        {"Cancel & Refund $52.20", "red"}
      ]
    },
    %{
      id: "TK-7745",
      category: "missing-items",
      status: "pending",
      status_label: "PENDING",
      minutes_ago: 14,
      category_icon: "🍕",
      issue: "Customer says sides were missing from the order",
      customer: %{name: "James", rating: 4.6},
      merchant: %{name: "Smokehouse BBQ", tier: "Premium 10%"},
      driver: %{name: "Luis", lang: "🇲🇽 ES"},
      stage: "delivered",
      last_seen: "📍 Delivered 10 mins ago.",
      items: "1x Brisket Plate, 1x Mac & Cheese (Missing), 1x Cornbread (Missing)",
      total_value: 38.9,
      udo_saved: 9.8,
      actions: [{"Refund $8.50", "blue"}, {"Send Courier", "orange"}, {"Call Merchant", "gray"}]
    },
    %{
      id: "TK-6690",
      category: "safety",
      status: "in-progress",
      status_label: "IN PROGRESS",
      minutes_ago: 22,
      category_icon: "🚨",
      issue: "Driver reports minor accident, no injuries, food spilled",
      customer: %{name: "Rachel", rating: 4.9},
      merchant: %{name: "Sushi Palace", tier: "Elite 15%"},
      driver: %{name: "Tom", lang: "🇺🇸 EN"},
      stage: "in-transit",
      last_seen: "📍 Driver stopped at Main St & 5th Ave.",
      items: "2x Dragon Roll, 1x Miso Soup, 1x Edamame",
      total_value: 55.0,
      udo_saved: 15.2,
      actions: [
        {"Escalate to Safety Team", "red"},
        {"Redo Order (Free)", "orange"},
        {"Full Refund $55.00", "red"}
      ]
    }
  ]

  @categories [
    %{
      id: "safety",
      title: "Safety / Accident",
      priority: "HIGHEST",
      priority_color: "text-red-600",
      priority_bg: "bg-red-50 border-red-200",
      icon: "🚨"
    },
    %{
      id: "not-delivered",
      title: "Order Not Delivered",
      priority: "HIGH",
      priority_color: "text-orange-600",
      priority_bg: "bg-orange-50 border-orange-200",
      icon: "🚗"
    },
    %{
      id: "restaurant-closed",
      title: "Restaurant Closed / Busy",
      priority: "MEDIUM",
      priority_color: "text-yellow-600",
      priority_bg: "bg-yellow-50 border-yellow-200",
      icon: "🏪"
    },
    %{
      id: "missing-items",
      title: "Missing Items",
      priority: "STANDARD",
      priority_color: "text-blue-600",
      priority_bg: "bg-blue-50 border-blue-200",
      icon: "🍕"
    }
  ]

  @resolution_reasons [
    "Refunded",
    "Replacement Sent",
    "Resolved via Chat",
    "Duplicate Ticket",
    "No Action Needed",
    "Customer Unreachable",
    "Escalated to Management"
  ]

  # Fake replies in the chat window, by who you chat with.
  @auto_replies %{
    "customer" => [
      "Thank you for looking into this!",
      "How long will this take to resolve?",
      "Can I get an update please?",
      "I appreciate the help 😊",
      "Is there anything else you need from me?"
    ],
    "driver" => [
      "I'm on my way now.",
      "The restaurant was super busy.",
      "I had an issue finding the address.",
      "I can go back if needed.",
      "Let me check and get back to you."
    ],
    "merchant" => [
      "We're preparing the order now.",
      "The item is out of stock.",
      "We can remake the order.",
      "Our kitchen is backed up.",
      "We'll have it ready in 10 mins."
    ]
  }

  @stages ["ordered", "preparing", "in-transit", "delivered"]

  @status_colors %{
    "critical" => %{bg: "bg-red-100", text: "text-red-700", border: "border-red-300"},
    "urgent" => %{bg: "bg-orange-100", text: "text-orange-700", border: "border-orange-300"},
    "in-progress" => %{bg: "bg-blue-100", text: "text-blue-700", border: "border-blue-300"},
    "pending" => %{bg: "bg-gray-100", text: "text-gray-600", border: "border-gray-300"},
    "closed" => %{bg: "bg-gray-100", text: "text-gray-500", border: "border-gray-200"}
  }

  @action_colors %{
    "red" => "bg-red-50 text-red-700 border-red-200 hover:bg-red-100",
    "orange" => "bg-orange-50 text-orange-700 border-orange-200 hover:bg-orange-100",
    "blue" => "bg-blue-50 text-blue-700 border-blue-200 hover:bg-blue-100",
    "gray" => "bg-gray-50 text-gray-700 border-gray-200 hover:bg-gray-100"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Customer Service · Admin",
       tickets: @tickets,
       categories: @categories,
       active_category: nil,
       show_closed: false,
       show_closed_only: false,
       # Ticket id => %{reason, notes}, for tickets closed on this page.
       closed: %{},
       closing: nil,
       close_reason: "",
       # nil, or %{id, name, role, ticket_id, messages}
       chat: nil
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_event("filter", %{"id" => id}, socket) do
    active =
      if socket.assigns.active_category == id and not socket.assigns.show_closed_only,
        do: nil,
        else: id

    {:noreply, assign(socket, active_category: active, show_closed_only: false)}
  end

  def handle_event("closed_only", _params, socket) do
    if socket.assigns.show_closed_only do
      {:noreply, assign(socket, show_closed_only: false)}
    else
      {:noreply, assign(socket, show_closed_only: true, active_category: nil)}
    end
  end

  def handle_event("toggle_show_closed", _params, socket),
    do: {:noreply, update(socket, :show_closed, &(!&1))}

  def handle_event("open_close", %{"id" => id}, socket),
    do: {:noreply, assign(socket, closing: find_ticket(id), close_reason: "")}

  def handle_event("cancel_close", _params, socket),
    do: {:noreply, assign(socket, closing: nil, close_reason: "")}

  def handle_event("close_form", %{"reason" => reason}, socket),
    do: {:noreply, assign(socket, close_reason: reason)}

  def handle_event("confirm_close", %{"reason" => reason} = params, socket)
      when reason in @resolution_reasons do
    %{id: id} = socket.assigns.closing
    resolution = %{reason: reason, notes: String.trim(params["notes"] || "")}

    {:noreply,
     socket
     |> update(:closed, &Map.put(&1, id, resolution))
     |> assign(closing: nil, close_reason: "")}
  end

  def handle_event("confirm_close", _params, socket), do: {:noreply, socket}

  def handle_event("open_chat", %{"ticket" => ticket_id, "role" => role, "name" => name}, socket) do
    chat = %{
      id: System.unique_integer([:positive]),
      name: name,
      role: role,
      ticket_id: ticket_id,
      messages: [
        %{from: "system", text: "Chat started with #{name} regarding ticket ##{ticket_id}"},
        %{from: role, text: "Hi, this is #{name}. I'm here to help resolve this issue."}
      ]
    }

    {:noreply, assign(socket, chat: chat)}
  end

  def handle_event("close_chat", _params, socket), do: {:noreply, assign(socket, chat: nil)}

  def handle_event("send_chat", %{"text" => text}, socket) do
    case {socket.assigns.chat, String.trim(text)} do
      {nil, _} ->
        {:noreply, socket}

      {_, ""} ->
        {:noreply, socket}

      {chat, text} ->
        Process.send_after(self(), {:auto_reply, chat.id}, 1000 + :rand.uniform(1500))
        {:noreply, assign(socket, chat: add_message(chat, "agent", text))}
    end
  end

  # The fake reply after you send a message. Skipped if that chat was closed meanwhile.
  @impl true
  def handle_info({:auto_reply, chat_id}, %{assigns: %{chat: %{id: chat_id} = chat}} = socket) do
    reply = Enum.random(Map.get(@auto_replies, chat.role, @auto_replies["customer"]))
    {:noreply, assign(socket, chat: add_message(chat, chat.role, reply))}
  end

  def handle_info({:auto_reply, _chat_id}, socket), do: {:noreply, socket}

  # For the Customer Service card on /a: [{category, open count}], highest priority first.
  def open_by_category do
    Enum.map(@categories, fn cat ->
      {cat, Enum.count(@tickets, &(&1.category == cat.id and &1.status != "closed"))}
    end)
  end

  defp add_message(chat, from, text),
    do: %{chat | messages: chat.messages ++ [%{from: from, text: text}]}

  defp find_ticket(id), do: Enum.find(@tickets, &(&1.id == id))

  defp closed?(closed, ticket), do: Map.has_key?(closed, ticket.id) or ticket.status == "closed"

  defp visible(assigns) do
    %{tickets: tickets, closed: closed} = assigns

    if assigns.show_closed_only do
      Enum.filter(tickets, &closed?(closed, &1))
    else
      tickets
      |> Enum.filter(&(is_nil(assigns.active_category) or &1.category == assigns.active_category))
      |> Enum.filter(&(assigns.show_closed or not closed?(closed, &1)))
    end
  end

  defp open_count(assigns, cat_id),
    do: Enum.count(assigns.tickets, &(&1.category == cat_id and not closed?(assigns.closed, &1)))

  defp list_title(%{show_closed_only: true}), do: "Closed Tickets"
  defp list_title(%{active_category: nil}), do: "All Tickets"

  defp list_title(%{active_category: id, categories: cats}),
    do: Enum.find_value(cats, "All", &(&1.id == id && &1.title)) <> " Tickets"

  defp money(n), do: :erlang.float_to_binary(n / 1, decimals: 2)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        filtered: visible(assigns),
        total_closed: Enum.count(assigns.tickets, &closed?(assigns.closed, &1))
      )

    assigns = assign(assigns, total_open: length(assigns.tickets) - assigns.total_closed)

    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">🛟 Customer Service</h1>
      </div>
      <p class="text-sm text-gray-500 mb-6">
        Ticket dashboard & support tools <span class="ml-2 text-yellow-600">● Demo data</span>
      </p>

      <h2 class="text-lg font-semibold text-gray-800 mb-1 flex items-center gap-2">
        <span class="w-2 h-2 bg-green-500 rounded-full inline-block"></span> Ticket Categories
      </h2>
      <p class="text-sm text-gray-500 mb-6">The "Food Delivery" basics — click to filter</p>

      <div class="grid grid-cols-2 md:grid-cols-5 gap-3 mb-8">
        <button
          :for={cat <- @categories}
          id={"cat-#{cat.id}"}
          type="button"
          phx-click="filter"
          phx-value-id={cat.id}
          class={[
            "text-left bg-white rounded-xl p-4 border-2 transition-all hover:shadow-md",
            if(@active_category == cat.id and not @show_closed_only,
              do: "#{cat.priority_bg} #{cat.priority_color} border-current",
              else: "border-gray-200"
            )
          ]}
        >
          <div class="flex items-center gap-2 mb-1">
            <span class="text-xl">{cat.icon}</span>
            <span class="text-2xl font-bold">{open_count(assigns, cat.id)}</span>
          </div>
          <p class="text-xs font-semibold">{cat.title}</p>
          <p class={["text-[10px] font-bold mt-1", cat.priority_color]}>{cat.priority}</p>
        </button>
        <button
          id="cat-closed"
          type="button"
          phx-click="closed_only"
          class={[
            "text-left rounded-xl p-4 border-2 transition-all hover:shadow-md",
            if(@show_closed_only,
              do: "bg-gray-700 text-white border-gray-700",
              else: "bg-gray-50 border-gray-200 hover:bg-gray-100"
            )
          ]}
        >
          <div class="flex items-center gap-2 mb-1">
            <span class="text-xl">✅</span>
            <span class={[
              "text-2xl font-bold",
              if(@show_closed_only, do: "text-white", else: "text-gray-400")
            ]}>
              {@total_closed}
            </span>
          </div>
          <p class={[
            "text-xs font-semibold",
            if(@show_closed_only, do: "text-white", else: "text-gray-600")
          ]}>
            Closed Tickets
          </p>
          <p class={[
            "text-[10px] font-bold mt-1",
            if(@show_closed_only, do: "text-gray-300", else: "text-gray-400")
          ]}>
            RESOLVED
          </p>
        </button>
      </div>

      <div class="flex items-center justify-between mb-4">
        <div class="flex items-center gap-3">
          <h2 class="text-lg font-semibold text-gray-800">{list_title(assigns)}</h2>
          <span class="text-sm text-gray-500">
            {length(@filtered)} ticket{if length(@filtered) != 1, do: "s"}
            <span :if={@total_closed > 0}>· {@total_open} open · {@total_closed} closed</span>
          </span>
        </div>
        <button
          :if={@total_closed > 0}
          id="toggle-closed"
          type="button"
          phx-click="toggle_show_closed"
          class={[
            "text-xs font-semibold px-3 py-1.5 rounded-lg border transition",
            if(@show_closed,
              do: "bg-gray-800 text-white border-gray-800",
              else: "bg-white text-gray-700 border-gray-300 hover:bg-gray-50"
            )
          ]}
        >
          {if @show_closed, do: "Hide Closed", else: "Show Closed (#{@total_closed})"}
        </button>
      </div>

      <div id="tickets" class="space-y-4">
        <.ticket_card
          :for={ticket <- @filtered}
          ticket={ticket}
          resolution={@closed[ticket.id]}
          is_closed={closed?(@closed, ticket)}
        />
      </div>

      <div :if={@filtered == []} class="text-center py-12 text-gray-400">
        <p class="text-lg">
          {if @show_closed, do: "No tickets in this view", else: "All tickets have been closed! 🎉"}
        </p>
        <button
          :if={not @show_closed and @total_closed > 0}
          type="button"
          phx-click="toggle_show_closed"
          class="mt-2 text-sm text-blue-500 hover:underline"
        >
          Show closed tickets
        </button>
      </div>

      <.close_modal :if={@closing} ticket={@closing} reason={@close_reason} />
      <.chat_window :if={@chat} chat={@chat} />
    </div>
    """
  end

  attr :ticket, :map, required: true
  attr :resolution, :map, default: nil
  attr :is_closed, :boolean, required: true

  defp ticket_card(assigns) do
    assigns =
      assign(assigns,
        sc:
          if(assigns.is_closed,
            do: @status_colors["closed"],
            else: Map.get(@status_colors, assigns.ticket.status, @status_colors["pending"])
          ),
        action_colors: @action_colors
      )

    ~H"""
    <div
      id={"ticket-#{@ticket.id}"}
      class={[
        "bg-white rounded-xl border shadow-sm overflow-hidden transition",
        @sc.border,
        @is_closed && "opacity-60"
      ]}
    >
      <div class={["px-5 py-3 flex items-center justify-between border-b", @sc.bg, @sc.border]}>
        <div class="flex items-center gap-2">
          <span class="text-lg">{@ticket.category_icon}</span>
          <span class={[
            "text-xs font-bold px-2 py-0.5 rounded-full border",
            @sc.bg,
            @sc.text,
            @sc.border
          ]}>
            {if @is_closed, do: "✓ CLOSED", else: @ticket.status_label}
          </span>
          <span class="text-sm font-bold text-gray-900">#{@ticket.id}</span>
        </div>
        <div :if={not @is_closed} class="flex items-center gap-3">
          <span class={[
            "text-sm font-bold",
            if(@ticket.minutes_ago > 30, do: "text-orange-600", else: "text-gray-600")
          ]}>
            {@ticket.minutes_ago}m ago
          </span>
          <button
            type="button"
            phx-click="open_close"
            phx-value-id={@ticket.id}
            class="text-xs font-bold px-3 py-1 rounded-lg bg-gray-800 text-white hover:bg-gray-700 transition"
          >
            Close Ticket
          </button>
        </div>
      </div>

      <div class="p-5 space-y-4">
        <p class="text-sm text-gray-700 font-medium">{@ticket.issue}</p>

        <div
          :if={@is_closed and @resolution}
          class="bg-green-50 border border-green-200 rounded-lg px-4 py-3"
        >
          <div class="flex items-center gap-2 mb-1">
            <span class="text-green-600 text-sm">✓</span>
            <span class="text-xs font-bold text-green-700">Resolved: {@resolution.reason}</span>
          </div>
          <p :if={@resolution.notes != ""} class="text-xs text-green-600 ml-5">{@resolution.notes}</p>
        </div>

        <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <div class="flex items-center gap-2 bg-gray-50 rounded-lg px-3 py-2">
            <span class="text-base">👤</span>
            <div class="flex-1 min-w-0">
              <p class="text-xs font-semibold text-gray-900 truncate">{@ticket.customer.name}</p>
              <p class="text-[10px] text-gray-500">{@ticket.customer.rating}⭐</p>
            </div>
            <div class="flex gap-1">
              <.icon_button title="Call" hover="hover:bg-green-50">📞</.icon_button>
              <.icon_button
                title="Chat"
                ticket={@ticket.id}
                role="customer"
                name={@ticket.customer.name}
              >💬</.icon_button>
            </div>
          </div>
          <div class="flex items-center gap-2 bg-gray-50 rounded-lg px-3 py-2">
            <span class="text-base">🍕</span>
            <div class="flex-1 min-w-0">
              <p class="text-xs font-semibold text-gray-900 truncate">{@ticket.merchant.name}</p>
              <p class="text-[10px] text-gray-500">[{@ticket.merchant.tier}]</p>
            </div>
            <.icon_button
              title="Chat"
              ticket={@ticket.id}
              role="merchant"
              name={@ticket.merchant.name}
            >💬</.icon_button>
          </div>
          <div class="flex items-center gap-2 bg-gray-50 rounded-lg px-3 py-2">
            <span class="text-base">🚗</span>
            <div class="flex-1 min-w-0">
              <p class="text-xs font-semibold text-gray-900 truncate">{@ticket.driver.name}</p>
              <p class="text-[10px] text-gray-500">{@ticket.driver.lang}</p>
            </div>
            <div class="flex gap-1">
              <.icon_button title="Call" hover="hover:bg-green-50">📞</.icon_button>
              <.icon_button title="Chat" ticket={@ticket.id} role="driver" name={@ticket.driver.name}>💬</.icon_button>
            </div>
          </div>
        </div>

        <div class="space-y-2">
          <.progress_bar stage={@ticket.stage} />
          <p class="text-xs text-gray-600">{@ticket.last_seen}</p>
          <p class="text-xs text-gray-500">
            <span class="font-semibold">Items:</span> {@ticket.items}
          </p>
        </div>

        <div class="flex items-center gap-3">
          <span class="text-lg font-bold text-gray-900">${money(@ticket.total_value)}</span>
          <span class="text-xs font-semibold text-green-700 bg-green-100 border border-green-200 px-2 py-0.5 rounded-full">
            Saved ${money(@ticket.udo_saved)}
          </span>
        </div>

        <div :if={not @is_closed} class="flex flex-wrap gap-2 pt-2 border-t border-gray-100">
          <button
            :for={{label, color} <- @ticket.actions}
            type="button"
            class={[
              "text-xs font-semibold px-3 py-1.5 rounded-lg border transition",
              @action_colors[color]
            ]}
          >
            {label}
          </button>
        </div>
      </div>
    </div>
    """
  end

  # Small square Call / Chat button. With a role it opens the chat window; Call does nothing yet.
  attr :title, :string, required: true
  attr :hover, :string, default: "hover:bg-blue-50"
  attr :ticket, :string, default: nil
  attr :role, :string, default: nil
  attr :name, :string, default: nil
  slot :inner_block, required: true

  defp icon_button(assigns) do
    ~H"""
    <button
      type="button"
      title={@title}
      phx-click={@role && "open_chat"}
      phx-value-ticket={@ticket}
      phx-value-role={@role}
      phx-value-name={@name}
      class={[
        "w-6 h-6 rounded bg-white border border-gray-200 flex items-center justify-center text-[10px]",
        @hover
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  attr :stage, :string, required: true

  defp progress_bar(assigns) do
    assigns =
      assign(assigns,
        stages: Enum.with_index(@stages),
        idx: Enum.find_index(@stages, &(&1 == assigns.stage)) || -1
      )

    ~H"""
    <div class="flex items-center gap-1">
      <div :for={{s, i} <- @stages} class="flex-1 flex items-center gap-1">
        <div
          class={["h-2 flex-1 rounded-full", if(i <= @idx, do: "bg-green-500", else: "bg-gray-200")]}
          title={s}
        >
        </div>
      </div>
      <span class="text-[10px] text-gray-500 ml-1 uppercase font-semibold">{@stage}</span>
    </div>
    """
  end

  attr :ticket, :map, required: true
  attr :reason, :string, required: true

  defp close_modal(assigns) do
    assigns = assign(assigns, reasons: @resolution_reasons)

    ~H"""
    <div
      id="close-modal"
      class="fixed inset-0 z-50 flex items-center justify-center bg-black/40"
      phx-window-keydown="cancel_close"
      phx-key="Escape"
    >
      <div
        class="bg-white rounded-2xl shadow-2xl w-full max-w-md mx-4 overflow-hidden"
        phx-click-away="cancel_close"
      >
        <div class="bg-gray-800 px-5 py-4 flex items-center justify-between">
          <div>
            <p class="text-sm font-bold text-white">Close Ticket #{@ticket.id}</p>
            <p class="text-xs text-gray-400 mt-0.5">{@ticket.issue}</p>
          </div>
          <button
            type="button"
            phx-click="cancel_close"
            class="w-7 h-7 rounded-full bg-white/10 hover:bg-white/20 flex items-center justify-center text-white text-sm transition"
          >
            ✕
          </button>
        </div>
        <form id="close-form" phx-change="close_form" phx-submit="confirm_close" class="p-5 space-y-4">
          <div>
            <label for="close-reason" class="block text-xs font-bold text-gray-700 mb-1.5">Resolution Reason *</label>
            <select
              id="close-reason"
              name="reason"
              class="w-full border border-gray-300 rounded-lg px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-blue-400 bg-white"
            >
              <option value="">— Select a reason —</option>
              <option :for={r <- @reasons} value={r} selected={r == @reason}>{r}</option>
            </select>
          </div>
          <div>
            <label for="close-notes" class="block text-xs font-bold text-gray-700 mb-1.5">Notes (optional)</label>
            <textarea
              id="close-notes"
              name="notes"
              rows="3"
              placeholder="Add any internal notes..."
              class="w-full border border-gray-300 rounded-lg px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-blue-400 resize-none"
            ></textarea>
          </div>
          <div class="flex gap-3 pt-2">
            <button
              type="button"
              phx-click="cancel_close"
              class="flex-1 px-4 py-2.5 rounded-lg border border-gray-300 text-sm font-semibold text-gray-700 hover:bg-gray-50 transition"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={@reason == ""}
              class={[
                "flex-1 px-4 py-2.5 rounded-lg text-sm font-bold text-white transition",
                if(@reason != "",
                  do: "bg-green-600 hover:bg-green-700",
                  else: "bg-gray-300 cursor-not-allowed"
                )
              ]}
            >
              ✓ Close Ticket
            </button>
          </div>
        </form>
      </div>
    </div>
    """
  end

  attr :chat, :map, required: true

  defp chat_window(assigns) do
    assigns =
      assign(assigns,
        role_icon: %{"customer" => "👤", "merchant" => "🍕"}[assigns.chat.role] || "🚗",
        role_color:
          %{"customer" => "bg-blue-500", "merchant" => "bg-orange-500"}[assigns.chat.role] ||
            "bg-green-500"
      )

    ~H"""
    <div
      id="chat-window"
      class="fixed bottom-4 right-4 w-96 max-w-[calc(100vw-2rem)] h-[500px] bg-white rounded-2xl shadow-2xl border border-gray-200 flex flex-col z-50 overflow-hidden"
    >
      <div class={["px-4 py-3 flex items-center justify-between", @role_color]}>
        <div class="flex items-center gap-2">
          <span class="text-lg">{@role_icon}</span>
          <div>
            <p class="text-sm font-bold text-white">{@chat.name}</p>
            <p class="text-[10px] text-white/80">Ticket #{@chat.ticket_id} · {@chat.role}</p>
          </div>
        </div>
        <button
          type="button"
          phx-click="close_chat"
          class="w-7 h-7 rounded-full bg-white/20 hover:bg-white/30 flex items-center justify-center text-white text-sm transition"
        >
          ✕
        </button>
      </div>
      <div
        id={"chat-messages-#{@chat.id}"}
        phx-hook=".ScrollBottom"
        class="flex-1 overflow-y-auto p-4 space-y-3 bg-gray-50"
      >
        <div
          :for={msg <- @chat.messages}
          class={["flex", if(msg.from == "agent", do: "justify-end", else: "justify-start")]}
        >
          <div class={[
            "max-w-[80%] rounded-2xl px-3 py-2 text-sm",
            case msg.from do
              "agent" ->
                "bg-blue-500 text-white rounded-br-sm"

              "system" ->
                "bg-gray-200 text-gray-600 text-xs text-center w-full max-w-full rounded-none"

              _ ->
                "bg-white text-gray-900 border border-gray-200 rounded-bl-sm"
            end
          ]}>
            <p
              :if={msg.from not in ["system", "agent"]}
              class="text-[10px] font-semibold text-gray-500 mb-0.5"
            >
              {@chat.name}
            </p>
            <p>{msg.text}</p>
          </div>
        </div>
      </div>
      <%!-- A new form id after each message clears the text box. --%>
      <form
        id={"chat-form-#{length(@chat.messages)}"}
        phx-submit="send_chat"
        class="p-3 border-t border-gray-200 bg-white flex gap-2"
      >
        <input
          type="text"
          name="text"
          autocomplete="off"
          phx-mounted={JS.focus()}
          placeholder="Type a message..."
          class="flex-1 border border-gray-300 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-blue-400 focus:border-transparent"
        />
        <button
          type="submit"
          class="bg-blue-500 hover:bg-blue-600 text-white rounded-xl px-4 py-2 text-sm font-semibold transition"
        >
          Send
        </button>
      </form>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".ScrollBottom">
      // Keeps the chat scrolled to the newest message.
      export default {
        mounted() { this.el.scrollTop = this.el.scrollHeight },
        updated() { this.el.scrollTo({ top: this.el.scrollHeight, behavior: "smooth" }) }
      }
    </script>
    """
  end
end
