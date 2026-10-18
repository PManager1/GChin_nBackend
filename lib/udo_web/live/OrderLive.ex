defmodule UdoWeb.OrderLive do
  use UdoWeb, :live_view
  alias Udo.Orders
  alias Udo.Orders.Reorder
  alias Decimal

  @page_size 20

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    if connected?(socket) && user do
      {:ok, orders, next_cursor} = Orders.page_user_orders(user.id, limit: @page_size)

      {:ok,
       assign(socket,
         page_title: "Orders · #{Udo.SiteVariables.company_name()}",
         orders: orders,
         filtered_orders: orders,
         reorderable: Reorder.reorderable_ids(orders),
         reorder_busy: false,
         reorder_prompt: nil,
         next_cursor: next_cursor,
         search_query: "",
         loading: false,
         loading_more: false,
         has_more: next_cursor != nil,
         error: nil,
         show_chat: false,
         active_chat_order_id: nil,
         chat_messages: [],
         message_input: "", typing_label: nil, typing_timer: nil, last_typing_sent_at: 0,
         full_bleed: true
       ), layout: {UdoWeb.Layouts, :app}}
    else
      {:ok,
       assign(socket,
         page_title: "Orders · #{Udo.SiteVariables.company_name()}",
         orders: [],
         filtered_orders: [],
         reorderable: MapSet.new(),
         reorder_busy: false,
         reorder_prompt: nil,
         next_cursor: nil,
         search_query: "",
         loading: true,
         loading_more: false,
         has_more: false,
         error: nil,
        show_chat: false,
        active_chat_order_id: nil,
        chat_messages: [],
        message_input: "", typing_label: nil, typing_timer: nil, last_typing_sent_at: 0,
         full_bleed: true
       ), layout: {UdoWeb.Layouts, :app}}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50">
      <div class="max-w-6xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
        <div class="mb-8">
          <h1 class="text-2xl sm:text-3xl font-bold text-gray-900">Your Orders</h1>
            <p class="text-sm text-gray-500 mt-1">Your complete order history</p>

          <div class="mt-5 max-w-md">
            <form phx-change="search" phx-submit="search" class="relative">
              <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
              </svg>
              <input
                type="text"
                name="search_query"
                value={@search_query}
                phx-debounce="300"
                placeholder="Search your past orders"
                class="w-full pl-10 pr-10 py-3 bg-gray-100 rounded-xl border-0 focus:outline-none focus:ring-2 focus:ring-orange-400 text-sm"
              />
              <%= if @search_query != "" do %>
                <button
                  type="button"
                  phx-click="clear_search"
                  class="absolute right-2 top-1/2 -translate-y-1/2 w-6 h-6 flex items-center justify-center text-gray-400 hover:text-gray-600 rounded-full bg-white"
                  aria-label="Clear search"
                >
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
                  </svg>
                </button>
              <% end %>
            </form>
          </div>
        </div>

        <%= if @loading do %>
          <div class="flex items-center justify-center min-h-[400px]">
            <div class="animate-spin rounded-full h-12 w-12 border-4 border-orange-500 border-t-transparent"></div>
          </div>
        <% else %>
          <%= if @error do %>
            <div class="bg-red-50 border border-red-200 rounded-2xl p-6 text-center">
              <p class="text-red-700 font-medium"><%= @error %></p>
            </div>
          <% else %>
            <div class="space-y-4">
              <%= if Enum.empty?(@filtered_orders) && String.trim(@search_query) == "" do %>
                <div class="bg-white rounded-2xl shadow-sm border border-gray-200 p-12 text-center">
                  <svg class="w-16 h-16 text-gray-300 mx-auto mb-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M16 11V7a4 4 0 00-8 0v4M5 9h14l1 12H4L5 9z" />
                  </svg>
                  <p class="text-gray-500 text-lg font-medium">No orders yet</p>
                  <p class="text-gray-400 text-sm mt-2">Your order history will appear here</p>
                </div>
              <% else %>
                <%= if String.trim(@search_query) != "" && Enum.empty?(@filtered_orders) do %>
                  <div class="bg-white rounded-2xl shadow-sm border border-gray-200 p-12 text-center">
                    <svg class="w-16 h-16 text-gray-300 mx-auto mb-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
                    </svg>
                    <p class="text-gray-500 text-lg font-medium"><%= String.trim(@search_query) %></p>
                    <p class="text-gray-400 text-sm mt-2">No past purchases match your search</p>
                  </div>
                <% else %>
                  <%= for order <- @filtered_orders do %>
                    <div class="bg-white rounded-2xl shadow-sm border border-gray-200 p-6 hover:shadow-lg transition-shadow">
                      <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-4 mb-4 pb-4 border-b border-gray-100">
                        <.link navigate={~p"/gstore/#{order.brand_id}"} class="flex items-center gap-3 min-w-0 group" title={"Visit #{order.brand_name || "Store"}"}>
                          <div class="w-12 h-12 bg-gray-100 rounded-xl overflow-hidden flex items-center justify-center flex-shrink-0 group-hover:ring-2 group-hover:ring-orange-400 group-hover:ring-offset-1 transition">
                            <%= if order.brand_logo_url && order.brand_logo_url != "" do %>
                              <img src={order.brand_logo_url} alt={order.brand_name} class="w-full h-full object-cover" />
                            <% else %>
                              <span class="text-sm font-bold text-gray-600">
                                <%= String.slice(order.brand_name || "S", 0, 1) |> String.upcase() %>
                              </span>
                            <% end %>
                          </div>
                          <div class="min-w-0">
                            <p class="font-semibold text-gray-900 truncate group-hover:text-orange-600 transition">
                              <%= order.brand_name || "Store" %>
                            </p>
                            <p class="mt-0.5 flex items-center gap-1.5 text-sm text-gray-500 truncate">
                              <span class="font-medium text-gray-700"><%= order.order_number %></span>
                              <span aria-hidden="true">·</span>
                              <svg class="w-4 h-4 text-orange-500 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                                <path stroke-linecap="round" stroke-linejoin="round" d="M8 7V3m8 4V3M3 9h18M5 5h14a1 1 0 011 1v13a1 1 0 01-1 1H5a1 1 0 01-1-1V6a1 1 0 011-1z" />
                              </svg>
                              <%= format_date(order.inserted_at) %>
                            </p>
                          </div>
                        </.link>
                        <div class="flex flex-wrap items-center gap-2">
                          <span class="px-3 py-1 rounded-full text-xs font-semibold bg-purple-100 text-purple-700">
                            Delivery
                          </span>
                          <span class={["px-3 py-1 rounded-full text-xs font-semibold", status_color(order.status)]}>
                            <%= format_status(order.status) %>
                          </span>
                          <button
                            :if={MapSet.member?(@reorderable, order.id)}
                            type="button"
                            phx-click="reorder"
                            phx-value-order-id={order.id}
                            phx-disable-with="Adding…"
                            disabled={@reorder_busy}
                            class="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold text-white bg-orange-500 hover:bg-orange-600 disabled:opacity-50 transition"
                          >
                            <svg class="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2.5">
                              <path stroke-linecap="round" stroke-linejoin="round" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
                            </svg>
                            Order again
                          </button>
                          <button
                            phx-click="open_chat"
                            phx-value-order-id={order.id}
                            class="px-3 py-1.5 text-xs font-semibold text-white bg-orange-500 hover:bg-orange-600 rounded-lg shadow-sm flex items-center gap-1 transition"
                          >
                            <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 12h.01M12 12h.01M16 12h.01M21 12c0 4.418-4.03 8-9 8a9.863 9.863 0 01-4.255-.949L3 20l1.395-3.72C3.512 15.042 3 13.574 3 12c0-4.418 4.03-8 9-8s9 3.582 9 8z" />
                            </svg>
                            Chat
                          </button>
                          <.link
                            navigate={~p"/orders/#{order.id}"}
                            class="inline-flex items-center gap-1.5 text-xs font-semibold text-gray-700 hover:text-gray-900 bg-gray-100 hover:bg-gray-200 px-3 py-1.5 rounded-lg transition"
                          >
                            Details
                          </.link>
                          <%= if editable?(order) do %>
                            <.link
                              navigate={~p"/gstore/#{order.brand_id}"}
                              class="inline-flex items-center gap-1.5 text-xs font-semibold text-orange-600 hover:text-orange-700 bg-orange-50 hover:bg-orange-100 px-3 py-1.5 rounded-lg transition"
                            >
                              <svg class="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                                <path stroke-linecap="round" stroke-linejoin="round" d="M15.232 5.232l3.536 3.536m-2.036-5.036a2.5 2.5 0 113.536 3.536L6.5 21.036H3v-3.572L16.732 3.732z" />
                              </svg>
                              Edit items in store
                            </.link>
                          <% end %>
                        </div>
                      </div>

                      <.delivery_proof order={order} />

                      <div class="mb-4">
                        <div class="flex items-center gap-2 mb-2">
                          <p class="text-sm text-black">
                            <%= length(order.items_snapshot || []) %> <%= if length(order.items_snapshot || []) == 1, do: "item", else: "items" %>
                          </p>
                        </div>
                         <div class="space-y-2">
                          <%= for item <- order.items_snapshot || [] do %>
                            <%
                              image_url = item["image_url"] || item[:image_url] || item["image"] || item[:image]
                              name = item["name"] || item[:name] || "Item"
                              note = item["note"] || item[:note]
                              description = item["description"] || item[:description]
                              qty = item["qty"] || item[:qty] || 1
                              replacements = item["replacements"] || item[:replacements] || []
                            %>
                            <div class="rounded-xl border border-gray-100 bg-gray-50/60">
                              <div class="flex items-center gap-3 p-3 transition rounded-xl">
                                <div class="w-11 h-11 rounded-xl overflow-hidden bg-white flex-shrink-0">
                                  <%= if image_url && image_url != "" do %>
                                    <img src={image_url} alt={name} class="w-full h-full object-contain" />
                                  <% else %>
                                    <div class="w-full h-full flex items-center justify-center text-gray-300">📦</div>
                                  <% end %>
                                </div>


                                <div class="flex-1 min-w-0">
                                    <p class="text-sm font-semibold text-gray-900 truncate"><%= name %></p>
                                    <%= if description && description != "" do %>
                                      <p class="text-xs text-gray-500"><%= description %></p>
                                    <% end %>
                                    <%= if note && note != "" do %>
                                      <p class="text-xs text-gray-400 truncate">📝 <%= note %></p>
                                    <% end %>
                                  </div>

                                <div class="text-right flex-shrink-0 flex items-center gap-3">
                                  <%= if Udo.Picking.can_edit_item?(order, item) do %>
                                    <!-- Item Quantity Stepper -->
                                    <div class="flex items-center border border-gray-200 bg-white rounded-lg p-0.5">
                                      <button
                                        type="button"
                                        phx-click="update_item_qty"
                                        phx-value-order-id={order.id}
                                        phx-value-line-id={item["line_id"]}
                                        phx-value-action="dec"
                                        disabled={qty <= 1}
                                        class="w-6 h-6 flex items-center justify-center rounded-md text-gray-600 hover:bg-gray-100 disabled:opacity-30 disabled:cursor-not-allowed cursor-pointer"
                                      >
                                        -
                                      </button>
                                      <span class="px-2 text-xs font-semibold text-gray-800"><%= qty %></span>
                                      <button
                                        type="button"
                                        phx-click="update_item_qty"
                                        phx-value-order-id={order.id}
                                        phx-value-line-id={item["line_id"]}
                                        phx-value-action="inc"
                                        class="w-6 h-6 flex items-center justify-center rounded-md text-gray-600 hover:bg-gray-100 cursor-pointer"
                                      >
                                        +
                                      </button>
                                    </div>

                                    <!-- Delete Item Button -->
                                    <button
                                      type="button"
                                      phx-click="delete_item"
                                      phx-value-order-id={order.id}
                                      phx-value-line-id={item["line_id"]}
                                      class="p-1.5 rounded-lg text-gray-400 hover:text-red-600 hover:bg-red-50 transition cursor-pointer"
                                      title="Remove item"
                                    >
                                      <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                                        <path stroke-linecap="round" stroke-linejoin="round" d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
                                      </svg>
                                    </button>
                                  <% else %>
                                    <div>
                                      <p class="text-sm font-medium text-gray-600"><%= qty %> ×</p>
                                      <p class="text-sm font-bold text-orange-500">$<%= item_subtotal(item) %></p>
                                    </div>
                                  <% end %>
                                </div>
                              </div>



                              <%= if length(replacements) > 0 do %>
                                <div class="mx-3 mb-3 border-l-2 border-dashed border-orange-200 pl-3">
                                  <div class="flex items-center gap-1.5 mb-2 mt-1">
                                    <svg class="w-3.5 h-3.5 text-orange-500" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"/>
                                    </svg>
                                    <span class="text-[10px] font-bold uppercase tracking-wider text-orange-600">Backup choice</span>
                                    <span class="text-[10px] text-gray-400">· Substitute if out of stock</span>
                                  </div>
                                  <%= for r <- replacements do %>
                                    <%
                                      r_image = r["image"] || r[:image] || r["image_url"]
                                      r_name = r["name"] || r[:name] || "Backup item"
                                      r_price = r["price"] || r[:price] || "0.00"
                                    %>
                                    <div class="flex items-center gap-2 bg-white/70 border border-gray-100 rounded-lg px-2.5 py-2 mb-1.5 last:mb-0">
                                      <div class="w-8 h-8 rounded-md overflow-hidden bg-gray-100 flex-shrink-0">
                                        <%= if r_image && r_image != "" do %>
                                          <img src={r_image} alt={r_name} class="w-full h-full object-contain" />
                                        <% else %>
                                          <div class="w-full h-full flex items-center justify-center text-gray-300 text-sm">📦</div>
                                        <% end %>
                                      </div>
                                      <div class="flex-1 min-w-0">
                                        <p class="text-xs font-medium text-gray-800 truncate"><%= r_name %></p>
                                        <p class="text-[11px] text-gray-500">Charged only if substituted: $<%= to_money(r_price) %></p>
                                      </div>
                                    </div>
                                  <% end %>
                                </div>
                              <% end %>
                            </div>
                          <% end %>
                        </div>
                      </div>

                      <%= if String.trim(@search_query) == "" do %>
                        <div class="space-y-1 text-sm text-black pt-4 border-t border-gray-100">
                          <div class="flex items-center justify-between">
                            <span>Subtotal</span>
                            <span class="text-gray-900">$<%= to_money(order.subtotal) %></span>
                          </div>
                          <%= if Decimal.gt?(order.delivery_fee || Decimal.new("0"), Decimal.new("0")) do %>
                            <div class="flex items-center justify-between">
                              <span>Delivery Fee</span>
                              <span class="text-gray-900">$<%= to_money(order.delivery_fee) %></span>
                            </div>
                          <% end %>
                          <%= if Decimal.gt?(order.service_fee || Decimal.new("0"), Decimal.new("0")) do %>
                            <div class="flex items-center justify-between">
                              <span>Service Fee</span>
                              <span class="text-gray-900">$<%= to_money(order.service_fee) %></span>
                            </div>
                          <% end %>
                          <%= cond do %>
                            <% Udo.Picking.tax_pending?(order) -> %>
                              <%!-- Stripe Tax hasn't answered for the picked basket: nothing charged yet. --%>
                              <div class="flex items-center justify-between">
                                <span>Tax</span>
                                <span class="text-gray-500">Being finalized</span>
                              </div>
                              <p class="text-xs text-gray-500">Final total coming soon. Your card hasn't been charged yet.</p>
                            <% Decimal.gt?(order.tax || Decimal.new("0"), Decimal.new("0")) -> %>
                              <div class="flex items-center justify-between">
                                <span>Tax</span>
                                <span class="text-gray-900">$<%= to_money(order.tax) %></span>
                              </div>
                            <% true -> %>
                          <% end %>
                        </div>

                        <div class="flex items-center justify-between pt-4 border-t border-gray-100">
                          <span class="text-sm text-black-500">Total</span>
                          <span class="text-xl font-bold text-gray-900">$<%= to_money(order.total_amount) %></span>
                        </div>
                      <% end %>
                    </div>
                  <% end %>

                  <%= if @has_more do %>
                    <div class="pt-2 flex justify-center">
                      <button
                        phx-click="load_more"
                        disabled={@loading_more}
                        class="inline-flex items-center gap-2 px-6 py-2.5 rounded-full border border-gray-200 bg-white text-sm font-semibold text-gray-700 hover:border-orange-400 hover:text-orange-600 transition disabled:opacity-50 disabled:cursor-not-allowed"
                      >
                        <%= if @loading_more do %>
                          <div class="animate-spin rounded-full h-4 w-4 border-2 border-orange-500 border-t-transparent"></div>
                        <% else %>
                          <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2.5">
                            <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
                          </svg>
                        <% end %>
                        <%= if @loading_more, do: "Loading…", else: "Load more orders" %>
                      </button>
                    </div>
                  <% end %>
                <% end %>
              <% end %>
            </div>
          <% end %>
        <% end %>
      </div>



    <%= if @reorder_prompt do %>
      <div class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4" phx-window-keydown="reorder_cancel" phx-key="escape">
        <div class="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl" role="dialog" aria-modal="true" aria-labelledby="reorder-title">
          <h2 id="reorder-title" class="text-lg font-bold text-gray-900">Your cart already has items</h2>
          <p class="mt-2 text-sm text-gray-600">
            Your {@reorder_prompt.brand_name} cart has {@reorder_prompt.count} {if @reorder_prompt.count == 1, do: "item", else: "items"}.
            Replace them with this order, or add this order to them?
          </p>
          <div class="mt-5 flex flex-col gap-2">
            <button type="button" phx-click="reorder_confirm" phx-value-mode="replace" phx-disable-with="Replacing…" disabled={@reorder_busy}
              class="w-full rounded-xl bg-orange-500 px-4 py-2.5 text-sm font-bold text-white hover:bg-orange-600 disabled:opacity-50">
              Replace cart
            </button>
            <button type="button" phx-click="reorder_confirm" phx-value-mode="merge" phx-disable-with="Adding…" disabled={@reorder_busy}
              class="w-full rounded-xl border border-orange-500 px-4 py-2.5 text-sm font-bold text-orange-600 hover:bg-orange-50 disabled:opacity-50">
              Add to cart
            </button>
            <button type="button" phx-click="reorder_cancel" class="w-full rounded-xl px-4 py-2.5 text-sm font-semibold text-gray-600 hover:bg-gray-100">
              Cancel
            </button>
          </div>
        </div>
      </div>
    <% end %>

       <!-- OVERLAY SLIDING CHAT DRAWER -->
    <%= if @show_chat do %>
      <div class="fixed inset-0 bg-black/40 z-40 transition-opacity" phx-click="close_chat"></div>

      <div class="fixed inset-y-0 right-0 z-50 w-full max-w-md bg-white shadow-2xl flex flex-col border-l border-gray-200">
        <div class="p-4 bg-gray-50 border-b border-gray-200 flex items-center justify-between">
          <div>
            <h3 class="font-bold text-gray-900 text-sm">Order Chat</h3>
            <p class="text-xs text-gray-500">Order ID: <%= @active_chat_order_id %></p>
          </div>
          <button type="button" phx-click="close_chat" class="p-1.5 rounded-lg text-gray-400 hover:text-gray-600 hover:bg-gray-200">
            <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
            </svg>
          </button>
        </div>

        <div class="flex-1 p-4 overflow-y-auto space-y-3 bg-gray-50/50">
          <%= for msg <- @chat_messages do %>
            <div class={["flex flex-col max-w-[80%]", if(msg.sender_id == @current_user.id, do: "ml-auto items-end", else: "mr-auto items-start")]}>
              <div class={["px-3.5 py-2 rounded-2xl text-xs font-medium shadow-sm break-words", if(msg.sender_id == @current_user.id, do: "bg-orange-500 text-white rounded-br-none", else: "bg-white text-gray-800 border border-gray-200 rounded-bl-none")]}>
                <%= msg.body %>
              </div>
              <span class="text-[10px] text-gray-400 mt-1 px-1">
                <%= Calendar.strftime(msg.inserted_at, "%I:%M %p") %>
              </span>
            </div>
          <% end %>

          <%!-- iMessage-style "typing" bubble, shown as the next incoming message --%>
          <%= if @typing_label do %>
            <div class="flex mr-auto items-start" title={@typing_label}>
              <div class="px-3.5 py-3 rounded-2xl rounded-bl-none bg-white border border-gray-200 shadow-sm flex items-center gap-1">
                <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce"></span>
                <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce [animation-delay:150ms]"></span>
                <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce [animation-delay:300ms]"></span>
              </div>
            </div>
          <% end %>
        </div>

        <form phx-submit="send_message" phx-change="update_message_input" class="p-3 bg-white border-t border-gray-200 flex items-center gap-2">
          <input
            type="text"
            name="body"
            value={@message_input}
            placeholder="Type a message..."
            autocomplete="off"
            class="flex-1 text-xs border border-gray-300 rounded-lg px-3 py-2 focus:ring-1 focus:ring-orange-400 focus:border-orange-400 outline-none"
          />
          <button type="submit" class="px-3.5 py-2 bg-orange-500 hover:bg-orange-600 text-white text-xs font-bold rounded-lg transition shadow-sm">
            Send
          </button>
        </form>
      </div>
    <% end %>


    </div>
    """
  end


  # lib/udo_web/live/OrderLive.ex

  # Chat starts

  @impl true
  def handle_event("open_chat", %{"order-id" => order_id}, socket) do
    # order-id comes from the browser, so check it.
    if Udo.Messages.can_access_order?(socket.assigns.current_user, order_id) do
      open_chat(socket, order_id)
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("close_chat", _params, socket) do
    {:noreply,
    socket
    |> assign(:show_chat, false)
    |> assign(:active_chat_order_id, nil)
    |> assign(:message_input, "")
    |> clear_typing()}
  end


@impl true
def handle_event("update_message_input", %{"body" => body}, socket) do
    {:noreply,
     socket
     |> assign(:message_input, body)
     |> maybe_broadcast_typing(body)}
  end


@impl true
def handle_event("send_message", %{"body" => body}, socket) do
  trimmed_body = String.trim(body)
  order_id = socket.assigns.active_chat_order_id
  user = socket.assigns.current_user

  if trimmed_body != "" and not is_nil(order_id) and not is_nil(user) do
    case Udo.Messages.create_message(%{
      "order_id" => order_id,
      "sender_id" => user.id,
      "sender_role" => Udo.Messages.role_for(user, order_id),
      "body" => trimmed_body
    }) do
      {:ok, _message} ->
        # Message created & broadcasted via PubSub handle_info
        {:noreply,
         socket
         |> assign(:message_input, "")
         |> assign(:show_chat, true)}

      {:error, _changeset} ->
        {:noreply, assign(socket, :show_chat, true)}
    end
  else
    {:noreply, assign(socket, :show_chat, true)}
  end
end







  # Chat ends

  @impl true
  def handle_event("search", %{"search_query" => query}, socket) do
    {:noreply, assign(socket, search_query: query, filtered_orders: search(socket.assigns.orders, query))}
  end

  @impl true
  def handle_event("clear_search", _params, socket) do
    {:noreply, assign(socket, search_query: "", filtered_orders: socket.assigns.orders)}
  end

  @impl true
  def handle_event("load_more", _params, %{assigns: %{next_cursor: nil}} = socket), do: {:noreply, socket}

  def handle_event("load_more", _params, socket) do
    %{current_user: user, next_cursor: cursor} = socket.assigns
    {:ok, more, next_cursor} = Orders.page_user_orders(user.id, limit: @page_size, before: cursor)
    orders = socket.assigns.orders ++ more

    {:noreply,
     assign(socket,
       orders: orders,
       filtered_orders: search(orders, socket.assigns.search_query),
       reorderable: MapSet.union(socket.assigns.reorderable, Reorder.reorderable_ids(more)),
       next_cursor: next_cursor,
       has_more: next_cursor != nil,
       loading_more: false
     )}
  end

  # "Order again": rebuild the order into this store's cart, asking first if that
  # cart has items. Events that arrive while one is running (double clicks) are
  # dropped; the cart row lock in Reorder.into_cart/3 guards the server.
  @impl true
  def handle_event(event, _params, %{assigns: %{reorder_busy: true}} = socket)
      when event in ["reorder", "reorder_confirm"],
      do: {:noreply, socket}

  def handle_event("reorder", %{"order-id" => order_id}, socket) do
    {:noreply, reorder(socket, order_id, :check)}
  end

  def handle_event("reorder_confirm", %{"mode" => mode}, %{assigns: %{reorder_prompt: %{order_id: id}}} = socket)
      when mode in ["replace", "merge"] do
    {:noreply, reorder(socket, id, String.to_existing_atom(mode))}
  end

  def handle_event("reorder_confirm", _params, socket), do: {:noreply, socket}

  def handle_event("reorder_cancel", _params, socket), do: {:noreply, assign(socket, reorder_prompt: nil)}

  def handle_event("delete_item", %{"order-id" => order_id, "line-id" => line_id}, socket) do
    {:noreply, edit_item(socket, order_id, line_id, :remove)}
  end

  def handle_event("update_item_qty", %{"order-id" => order_id, "line-id" => line_id, "action" => action}, socket) do
    {:noreply, edit_item(socket, order_id, line_id, if(action == "inc", do: :inc, else: :dec))}
  end

  defp reorder(socket, order_id, mode) do
    case Reorder.into_cart(socket.assigns.current_user, order_id, mode) do
      {:ok, result} ->
        message =
          case Reorder.summary_text(result) do
            [] -> "Added to your cart."
            lines -> Enum.join(["Added to your cart." | lines], " ")
          end

        # Stays busy: we're leaving the page, so a queued click must not add again.
        socket
        |> assign(reorder_busy: true, reorder_prompt: nil)
        |> put_flash(:info, message)
        |> push_navigate(to: ~p"/checkout?brand_id=#{result.brand_id}")

      {:error, {:cart_not_empty, count}} ->
        order = Enum.find(socket.assigns.orders, &(&1.id == order_id))
        assign(socket, reorder_prompt: %{order_id: order_id, count: count, brand_name: (order && order.brand_name) || "store"})

      {:error, reason} ->
        socket |> assign(reorder_prompt: nil) |> put_flash(:error, Reorder.error_text(reason))
    end
  end




  # Helpers
  defp search(orders, query) do
    case query |> to_string() |> String.trim() |> String.downcase() do
      "" ->
        orders

      q ->
        Enum.filter(orders, fn order ->
          String.contains?(String.downcase(order.order_number || ""), q) or
            Enum.any?(order.items_snapshot || [], fn item ->
              String.contains?(String.downcase(item["name"] || item[:name] || ""), q)
            end)
        end)
    end
  end

  attr :order, :map, required: true

  @doc """
  "Where your order was left": the driver's photo (a 10-minute private link, only rendered for
  the order's own customer) and note, once the order is delivered. The box has a fixed size, so
  the page doesn't jump while the photo loads. Used here and on /orders/:id.
  """
  def delivery_proof(assigns) do
    assigns = assign(assigns, photo: Udo.Upload.UploadImage.signed_photo_url(assigns.order.delivery_photo_url))

    ~H"""
    <div
      :if={@order.status == "completed" and (@photo || @order.delivery_proof_note)}
      id={"delivery-proof-#{@order.id}"}
      class="mb-4 rounded-xl border border-gray-100 bg-gray-50/60 p-3"
    >
      <p class="text-sm font-semibold text-gray-900 mb-2">📦 Where your order was left</p>
      <a :if={@photo} href={@photo} target="_blank" rel="noopener" class="block">
        <img
          src={@photo}
          alt="Photo of where your order was left"
          class="w-full max-w-sm aspect-[4/3] object-cover rounded-lg bg-gray-100"
        />
      </a>
      <p :if={@order.delivery_proof_note} class="mt-2 text-sm text-gray-700">“{@order.delivery_proof_note}”</p>
    </div>
    """
  end

  @doc false
  def status_color(status) do
    case String.downcase(to_string(status || "pending")) do
      "completed" -> "bg-green-100 text-green-700"
      s when s in ["in_transit", "picked"] -> "bg-blue-100 text-blue-700"
      s when s in ["accepted", "confirmed", "picking"] -> "bg-amber-100 text-amber-700"
      "cancelled" -> "bg-red-100 text-red-700"
      _ -> "bg-gray-100 text-gray-700"
    end
  end

  defp format_status(status), do: Udo.Orders.Status.label(status)

  @doc false
  def to_money(nil), do: "0.00"
  def to_money(%Decimal{} = val), do: :erlang.float_to_binary(Decimal.to_float(val), decimals: 2)
  def to_money(val) when is_float(val), do: :erlang.float_to_binary(val, decimals: 2)
  def to_money(val) when is_integer(val), do: :erlang.float_to_binary(val * 1.0, decimals: 2)
  def to_money(val) when is_binary(val) do
    case Float.parse(val) do
      {float_val, _} -> :erlang.float_to_binary(float_val, decimals: 2)
      :error -> "0.00"
    end
  end

  defp item_subtotal(item) do
    qty = Map.get(item, "qty") || Map.get(item, :qty) || 1
    price = Map.get(item, "price") || Map.get(item, :price) || "0.00"

    qty_dec = Decimal.new(to_string(qty))
    price_dec = Decimal.new(to_string(price))

    Decimal.mult(qty_dec, price_dec) |> to_money()
  end

  defp format_date(nil), do: ""
  defp format_date(datetime) do
    Calendar.strftime(datetime, "%b %d, %Y · %I:%M %p")
  end


  # Edits go through Udo.Picking (locked, totals recomputed). Once a shopper
  # holds the order the line can't be edited; show the order as it is now.
  defp edit_item(socket, order_id, line_id, action) do
    user = socket.assigns.current_user

    {socket, updated} =
      case Udo.Picking.customer_edit(order_id, user, line_id, action) do
        {:ok, order} ->
          {socket, order}

        {:error, _reason} ->
          {put_flash(socket, :error, "This order can't be changed anymore."),
           Orders.get_user_order(user.id, order_id)}
      end

    orders =
      Enum.map(socket.assigns.orders, fn order ->
        if updated && order.id == updated.id, do: updated, else: order
      end)

    assign(socket, orders: orders, filtered_orders: search(orders, socket.assigns.search_query))
  end

  # The order can still be changed in the store: no shopper has it yet.
  defp editable?(order), do: Udo.Orders.Status.claimable?(order.status) and is_nil(order.shopper_id)

@impl true
def handle_info({:new_message, message}, socket) do
    # Only the open order's thread; we stay subscribed to earlier opened orders too.
    if message.order_id == socket.assigns.active_chat_order_id do
      socket =
        if message.sender_id != socket.assigns.current_user.id, do: clear_typing(socket), else: socket

      {:noreply,
       socket
       |> assign(:chat_messages, socket.assigns.chat_messages ++ [message])
       |> assign(:show_chat, true)}
    else
      {:noreply, socket}
    end
  end

@impl true
def handle_info({:typing, %{order_id: order_id, user_id: user_id}}, socket) do
    if order_id == socket.assigns.active_chat_order_id and user_id != socket.assigns.current_user.id do
      socket = clear_typing(socket)
      timer = Process.send_after(self(), :clear_typing, 3000)
      {:noreply, assign(socket, typing_label: "Provider is typing…", typing_timer: timer)}
    else
      {:noreply, socket}
    end
  end

@impl true
def handle_info(:clear_typing, socket) do
    {:noreply, assign(socket, typing_label: nil, typing_timer: nil)}
  end

  # Read receipts and claim revokes are for the apps; the customer always keeps access.
  def handle_info({event, _payload}, socket) when event in [:read, :chat_revoke, :played, :chat_closed], do: {:noreply, socket}

  defp open_chat(socket, order_id) do
    if connected?(socket) do
      Udo.Messages.subscribe(order_id)
    end

    messages = Udo.Messages.list_messages(order_id)

    {:noreply,
    socket
    |> assign(:show_chat, true)
    |> assign(:active_chat_order_id, order_id)
    |> assign(:chat_messages, messages)
    |> assign(:message_input, "")
    |> clear_typing()}
  end

  defp clear_typing(socket) do
    if socket.assigns.typing_timer, do: Process.cancel_timer(socket.assigns.typing_timer)
    assign(socket, typing_label: nil, typing_timer: nil)
  end

  # Tell the other side we're typing, at most once every 2s.
  defp maybe_broadcast_typing(socket, body) do
    now = System.system_time(:millisecond)
    order_id = socket.assigns.active_chat_order_id

    if String.trim(body) != "" and order_id && now - socket.assigns.last_typing_sent_at > 2000 do
      Udo.Messages.broadcast_typing(order_id, socket.assigns.current_user.id, "customer")
      assign(socket, :last_typing_sent_at, now)
    else
      socket
    end
  end
end
