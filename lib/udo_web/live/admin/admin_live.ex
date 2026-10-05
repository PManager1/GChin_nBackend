defmodule UdoWeb.AdminLive do
  use UdoWeb, :live_view

  # Dummy data: 12 cards -> 4 rows of 3
  @cards [
    %{id: 1, icon: "📦", title: "Orders Today", value: "128", trend: "+12%", color: "orange",
      details: ["Pending: 23", "In transit: 41", "Completed: 64"], note: "Peak hour was 6–7 PM."},
    %{id: 2, icon: "💵", title: "Send Text Notifications to All Providers", value: "Hello, how you doing", trend: "+8%", type: "grocery",
      details: ["Groceries: $5,120", "Restaurants: $2,780", "Tips: $520"], note: "Average order value is $65.78."},
    %{id: 3, icon: "🧑‍🤝‍🧑", title: "Active Users", value: "1,942", trend: "+3%", color: "blue",
      details: ["New signups: 87", "Returning: 1,855", "Churned: 12"], note: "Most active area: Washington, DC."},
    %{id: 4, icon: "🛵", title: "Drivers Online", value: "56", trend: "-2%", color: "purple",
      details: ["On delivery: 38", "Idle: 18", "Avg rating: 4.8"], note: "3 drivers flagged for late deliveries."},
    %{id: 5, icon: "🏬", title: "Stores", value: "73", trend: "+1", color: "amber",
      details: ["Open now: 61", "Closed: 12", "Pending approval: 4"], note: "Newest store: Fresh Mart."},
    %{id: 6, icon: "⏱️", title: "Avg Delivery Time", value: "32 min", trend: "-4 min", color: "teal",
      details: ["Standard: 38 min", "Priority: 24 min", "Scheduled: on time 96%"], note: "Improved since last week."},
    %{id: 7, icon: "⭐", title: "Reviews", value: "4.7", trend: "+0.1", color: "yellow",
      details: ["5 stars: 812", "4 stars: 203", "1–3 stars: 41"], note: "Top complaint: missing items."},
    %{id: 8, icon: "🔁", title: "Refunds", value: "9", trend: "-3", color: "red",
      details: ["Approved: 6", "Pending: 2", "Denied: 1"], note: "Total refunded: $214.50."},
    %{id: 9, icon: "💬", title: "Support Chats", value: "34", trend: "+5", color: "pink",
      details: ["Open: 7", "Resolved: 27", "Avg response: 2 min"], note: "Most chats are about delivery ETA."},
    %{id: 10, icon: "🏷️", title: "Promos Used", value: "211", trend: "+19%", color: "indigo",
      details: ["WELCOME10: 120", "FREESHIP: 64", "FALL25: 27"], note: "FALL25 expires Oct 31."},
    %{id: 11, icon: "🛒", title: "Abandoned Carts", value: "47", trend: "-6%", color: "gray",
      details: ["Avg cart value: $42", "Recovered: 11", "Reminder emails sent: 36"], note: "Most abandoned at checkout step."},
    %{id: 12, icon: "📍", title: "Delivery Zones", value: "8", trend: "0", color: "cyan",
      details: ["Busiest: Downtown", "Slowest: Northeast", "New zone planned: Arlington"], note: "Coverage expansion in review."}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket, page_title: "Admin · U-DO", cards: @cards, expanded_id: nil),
     layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("toggle_card", %{"id" => id}, socket) do
    id = String.to_integer(id)
    expanded_id = if socket.assigns.expanded_id == id, do: nil, else: id
    {:noreply, assign(socket, expanded_id: expanded_id)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="mb-8">
        <h1 class="text-2xl sm:text-3xl font-bold text-gray-900">Admin Dashboard</h1>
        <p class="text-sm text-gray-500 mt-1">Click a card to see more details</p>
      </div>

      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6 items-start">
        <%= for card <- @cards do %>
          <% expanded = @expanded_id == card.id %>
          <div
            phx-click="toggle_card"
            phx-value-id={card.id}
            class={[
              "cursor-pointer bg-white rounded-2xl border shadow-sm p-6 transition-all duration-300 hover:shadow-lg",
              if(expanded,
                do: "border-orange-400 ring-2 ring-orange-200",
                else: "border-gray-200"
              )
            ]}
          >
            <div class="flex items-start justify-between">
              <div class="flex items-center gap-3">
                <div class="w-12 h-12 rounded-xl bg-orange-50 flex items-center justify-center text-2xl">
                  {card.icon}
                </div>
                <div>
                  <p class="text-sm font-medium text-gray-500">{card.title}</p>
                  <p class="text-2xl font-bold text-gray-900">{card.value}</p>
                </div>
              </div>
              <div class="flex items-center gap-2">
                <span class={[
                  "px-2 py-0.5 rounded-full text-xs font-semibold",
                  if(String.starts_with?(card.trend, "-"),
                    do: "bg-red-50 text-red-600",
                    else: "bg-green-50 text-green-600"
                  )
                ]}>
                  {card.trend}
                </span>
                <svg
                  class={["w-5 h-5 text-gray-400 transition-transform", expanded && "rotate-180"]}
                  fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"
                >
                  <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
                </svg>
              </div>
            </div>

            <%!-- Details live inside the same card; grid-rows 0fr -> 1fr animates the height --%>
            <div class={[
              "grid transition-all duration-300 ease-in-out",
              if(expanded, do: "grid-rows-[1fr] opacity-100", else: "grid-rows-[0fr] opacity-0")
            ]}>
              <div class="overflow-hidden">
                <div class="mt-5 pt-5 border-t border-gray-100 space-y-2">
                  <%= for detail <- card.details do %>
                    <div class="rounded-lg bg-gray-50 px-3 py-2 text-sm font-medium text-gray-800">
                      {detail}
                    </div>
                  <% end %>
                  <p class="pt-1 text-sm text-gray-600">{card.note}</p>
                  <div class="h-20 rounded-xl bg-gradient-to-r from-orange-50 to-orange-100 flex items-end gap-1.5 p-2">
                    <%= for h <- [40, 65, 30, 80, 55, 90, 70] do %>
                      <div class="flex-1 rounded-t bg-orange-400" style={"height: #{h}%"}></div>
                    <% end %>
                  </div>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end
end
