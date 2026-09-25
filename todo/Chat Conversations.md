









On the web platform, the active order banner sits directly beneath your main navigation header and above the hero section ("Welcome to U-DO"). Because desktop screens offer abundant horizontal space, you can display the store brand, order status, progress indicator, and action buttons in a single inline notification banner.


Implementation Details for U-DO WebPositioning: Insert the banner component directly inside your main layout template or PageLive right below the header bar containing your address selector (7775 Chesapeake Bay Cou...) and user profile dropdown (JP Jay).   Visual Contrast: Use a subtle background fill (e.g., bg-orange-50 with an border-l-4 border-orange-500 accent border) so it stands out immediately without disrupting page navigation.Action Triggers:[Track Order] Button: Navigates directly to ~p"/orders/#{@active_order.id}".[💬 Chat] Button: Opens a slide-over drawer on the right side of the screen (ChatComponent) so the user can send messages to the shopper without leaving the store browsing page.




Desktop Web Active Order Banner Layout
+----------------------------------------------------------------------------------------------------+
|  [Logo] ALDI Order In Progress • 8 items                     ETA: 35-45 mins    [Track] [💬 Chat]  |
+----------------------------------------------------------------------------------------------------+









<%= if @active_order do %>
  <div class="bg-orange-50 border-l-4 border-orange-500 p-4 mx-auto max-w-7xl mt-2 rounded-r-lg shadow-sm transition-all">
    <div class="flex items-center justify-between flex-wrap gap-4">
      <div class="flex items-center space-x-3">
        <div class="p-2 bg-orange-100 rounded-full text-orange-600">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-6 w-6" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M16 11V7a4 4 0 00-8 0v4M5 9h14l1 12H4L5 9z" />
          </svg>
        </div>
        <div>
          <div class="flex items-center gap-2">
            <span class="font-bold text-gray-900 text-sm"><%= @active_order.brand_name %> Order In Progress</span>
            <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-semibold bg-orange-200 text-orange-800">
              <%= Phoenix.Naming.humanize(@active_order.status) %>
            </span>
          </div>
          <p class="text-xs text-gray-600 mt-0.5">
            Estimated arrival: <span class="font-medium text-gray-800">35–45 mins</span> • <%= @active_order.item_count %> items
          </p>
        </div>
      </div>

      <div class="flex items-center space-x-3">
        <.link navigate={~p"/orders/#{@active_order.id}"} class="px-4 py-2 text-xs font-bold text-gray-700 bg-white border border-gray-300 rounded-lg hover:bg-gray-50 transition shadow-sm">
          Track Order
        </.link>
        <button phx-click="toggle_chat_drawer" class="px-4 py-2 text-xs font-bold text-white bg-orange-500 rounded-lg hover:bg-orange-600 transition flex items-center gap-1.5 shadow-sm">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 12h.01M12 12h.01M16 12h.01M21 12c0 4.418-4.03 8-9 8a9.863 9.863 0 01-4.255-.949L3 20l1.395-3.72C3.512 15.042 3 13.574 3 12c0-4.418 4.03-8 9-8s9 3.582 9 8z" />
          </svg>
          Chat with Shopper
        </button>
      </div>
    </div>
  </div>
<% end %>


IOS 



Having an Active Order Banner/Bar on the Home Screen is actually a standard practice used by DoorDash, Uber Eats, and Instacart!

Putting a standalone chat icon in the top header next to notifications and cart can confuse users if they don't have an active order, or if they have multiple orders. Instead, platforms place an Active Order Banner directly on the home screen whenever an order is in progress.

How the Active Order Banner Works on the Home Screen
If a user places an order today that is scheduled or being fulfilled in a few hours, the home screen stays normal until the order becomes active or a shopper is assigned. Once that happens, a banner or card appears at the top or bottom of the home screen.

What the Home Screen Banner Looks Like:
Plaintext
┌────────────────────────────────────────────────────────┐
│ 🛒 ALDI Order • In Progress (Arriving 2:30 PM)          │
│ Alex is currently shopping for your 8 items.           │
│                                                        │
│ [ 🗺️ Track Order ]                 [ 💬 Chat with Alex ]│
└────────────────────────────────────────────────────────┘
Why This Design Pattern Works Well
Clear Context: Placing the [ 💬 Chat ] button directly inside the active order banner tells the user who they are chatting with (e.g., "Chat with Alex regarding your ALDI order").

One-Tap Access: If the user opens your app while their grocery order is being fulfilled, they don't have to navigate through "Account -> Order History -> Tracking -> Chat". The banner is right on the home screen, allowing them to tap Chat or Track Order immediately.

Dynamic Appearance:

No Active Order: The banner is hidden. The top header shows [ Notifications ] [ Cart ].

Active Order (Shopper Assigned/Shopping): The banner appears pinned to the home screen (either right below the header or fixed to the bottom above the tab bar). Tapping 💬 Chat opens the chat screen directly.

Order Completed: The banner disappears automatically (or converts to a "Rate your order" card).

Summary Recommendation
Header (Top Right): Keep it clean with [ Notifications ] [ Cart ].

Home Screen Body: Display a floating or top-pinned Active Live Order Card whenever order.status is active (e.g., :assigned, :shopping, :delivering). Put both the Track and Chat buttons right inside that card!


