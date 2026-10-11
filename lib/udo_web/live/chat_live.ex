defmodule UdoWeb.ChatLive do
  use UdoWeb, :live_view

  # Provider inbox: one thread per order, for orders nobody has claimed yet and
  # orders this provider claimed (see Udo.Messages.chat_role/2).

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    if Udo.Messages.provider?(user) do
      if connected?(socket), do: Udo.Messages.subscribe_providers(user)

      threads =
        if connected?(socket),
          do: Enum.map(Udo.Messages.list_threads(user), &Map.put(&1, :unread, &1.unread_count > 0)),
          else: []

      {:ok,
       assign(socket,
         page_title: "Chat · #{Udo.SiteVariables.company_name()}",
         threads: threads,
         active_order_id: nil,
         chat_header: nil,
         chat_messages: [],
         message_input: "",
         typing_by_order: %{},
         last_typing_sent_at: 0,
         full_bleed: true
       ), layout: {UdoWeb.Layouts, :app}}
    else
      {:ok,
       socket
       |> put_flash(:error, "Chat is only available to providers.")
       |> push_navigate(to: "/")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50">
      <div class="max-w-6xl mx-auto px-4 sm:px-6 lg:px-8 py-4 sm:py-8">
        <div class="mb-6">
          <h1 class="text-2xl sm:text-3xl font-bold text-gray-900">Chat</h1>
          <p class="text-sm text-gray-500 mt-1">Messages from customers about their orders</p>
        </div>

        <div class="bg-white rounded-2xl shadow-sm border border-gray-200 overflow-hidden flex h-[70dvh]">
          <!-- Threads -->
          <div class={[
            "w-full sm:w-80 border-r border-gray-200 overflow-y-auto flex-shrink-0",
            @active_order_id && "hidden sm:block"
          ]}>
            <%= if @threads == [] do %>
              <p class="p-6 text-sm text-gray-400 text-center">No conversations yet</p>
            <% end %>
            <%= for t <- @threads do %>
              <button
                type="button"
                phx-click="select_thread"
                phx-value-order-id={t.order_id}
                class={[
                  "w-full text-left px-4 py-3 border-b border-gray-100 hover:bg-orange-50 transition flex gap-3 items-start",
                  t.order_id == @active_order_id && "bg-orange-50"
                ]}
              >
                <div class="w-9 h-9 bg-orange-100 rounded-lg flex items-center justify-center flex-shrink-0">
                  <svg
                    class="w-5 h-5 text-orange-500"
                    fill="none"
                    stroke="currentColor"
                    viewBox="0 0 24 24"
                  >
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M16 11V7a4 4 0 00-8 0v4M5 9h14l1 12H4L5 9z"
                    />
                  </svg>
                </div>
                <div class="min-w-0 flex-1">
                  <div class="flex items-center justify-between gap-2">
                    <p class="text-sm font-semibold text-gray-900 truncate">{thread_title(t)}</p>
                    <span class="text-[10px] text-gray-400 flex-shrink-0">{Calendar.strftime(
                      t.last_at,
                      "%I:%M %p"
                    )}</span>
                  </div>
                  <p class="text-xs text-gray-500 truncate">{t.brand_name}</p>
                  <div class="flex items-center justify-between gap-2 mt-0.5">
                    <%= if Map.has_key?(@typing_by_order, t.order_id) do %>
                      <p class="text-xs italic text-orange-500 truncate">typing…</p>
                    <% else %>
                      <p class={[
                        "text-xs truncate",
                        if(t.unread, do: "font-semibold text-gray-900", else: "text-gray-500")
                      ]}>
                        {t.last_body}
                      </p>
                    <% end %>
                    <%= if t.unread do %>
                      <span class="w-2 h-2 rounded-full bg-orange-500 flex-shrink-0"></span>
                    <% end %>
                  </div>
                </div>
              </button>
            <% end %>
          </div>

          <!-- Active thread -->
          <div class={[
            "flex-1 flex-col min-w-0",
            if(@active_order_id, do: "flex", else: "hidden sm:flex")
          ]}>
            <%= if @active_order_id do %>
              <div class="p-4 bg-gray-50 border-b border-gray-200 flex items-center gap-3">
                <button
                  type="button"
                  phx-click="close_thread"
                  class="sm:hidden p-1 rounded-lg text-gray-500 hover:bg-gray-200"
                >
                  <svg class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M15 19l-7-7 7-7"
                    />
                  </svg>
                </button>
                <% active = Enum.find(@threads, &(&1.order_id == @active_order_id)) %>
                <div>
                  <h3 class="font-bold text-gray-900 text-sm">
                    {@chat_header || (active && thread_title(active))}
                  </h3>
                  <p class="text-xs text-gray-500">{active && active.brand_name}</p>
                </div>
              </div>

              <div
                id="provider-chat-messages"
                class="flex-1 p-4 overflow-y-auto space-y-3 bg-gray-50/50"
              >
                <%= for msg <- @chat_messages do %>
                  <div class={[
                    "flex flex-col max-w-[80%]",
                    if(msg.sender_id == @current_user.id,
                      do: "ml-auto items-end",
                      else: "mr-auto items-start"
                    )
                  ]}>
                    <span class="text-[10px] text-gray-400 mb-0.5 px-1">{sender_label(
                      msg,
                      @current_user
                    )}</span>
                    <a
                      :if={msg.image_url}
                      href={msg.image_url}
                      target="_blank"
                      rel="noopener"
                      class="block mb-1"
                    >
                      <%!-- Fixed box so the thumbnail can't collapse while loading --%>
                      <img
                        src={msg.image_url}
                        alt="📷 Photo"
                        loading="lazy"
                        class="w-full max-w-[220px] aspect-square rounded-2xl object-cover border border-gray-200 shadow-sm bg-gray-100"
                      />
                    </a>
                    <%!-- Voice: listen only on the web; the file is served with range support (Safari) --%>
                    <div
                      :if={msg.kind == "voice"}
                      class="px-2 py-1.5 rounded-2xl bg-white border border-gray-200 shadow-sm mb-1"
                    >
                      <%= if Udo.Messages.voice_expired?(msg) do %>
                        <span class="text-xs text-gray-500 px-1.5">🎤 Voice message expired</span>
                      <% else %>
                        <audio
                          controls
                          preload="none"
                          src={~p"/chat/audio/#{msg.id}"}
                          class="h-9 w-full max-w-[240px]"
                        >
                        </audio>
                        <span class="block text-[10px] text-gray-400 px-1.5">
                          🎤 {voice_length(msg.duration_ms)}{if msg.played_at && msg.sender_id == @current_user.id, do: " · Played"}
                        </span>
                      <% end %>
                    </div>
                    <div
                      :if={msg.body not in [nil, ""]}
                      class={[
                        "px-3.5 py-2 rounded-2xl text-xs font-medium shadow-sm break-words",
                        if(msg.sender_id == @current_user.id,
                          do: "bg-orange-500 text-white rounded-br-none",
                          else: "bg-white text-gray-800 border border-gray-200 rounded-bl-none"
                        )
                      ]}
                    >
                      {msg.body}
                    </div>
                    <span class="text-[10px] text-gray-400 mt-1 px-1">
                      {Calendar.strftime(msg.inserted_at, "%I:%M %p")}
                    </span>
                  </div>
                <% end %>

                <%!-- iMessage-style "typing" bubble, shown as the next incoming message --%>
                <%= if Map.has_key?(@typing_by_order, @active_order_id) do %>
                  <div class="flex flex-col mr-auto items-start">
                    <span class="text-[10px] text-gray-400 mb-0.5 px-1">{typing_label(
                      @typing_by_order[@active_order_id]
                    )}</span>
                    <div class="px-3.5 py-3 rounded-2xl rounded-bl-none bg-white border border-gray-200 shadow-sm flex items-center gap-1">
                      <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce"></span>
                      <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce [animation-delay:150ms]"></span>
                      <span class="w-1.5 h-1.5 rounded-full bg-gray-400 animate-bounce [animation-delay:300ms]"></span>
                    </div>
                  </div>
                <% end %>
              </div>

              <form
                phx-submit="send_message"
                phx-change="update_message_input"
                class="p-3 bg-white border-t border-gray-200 flex items-center gap-2"
              >
                <input
                  type="text"
                  name="body"
                  value={@message_input}
                  placeholder="Reply to customer..."
                  autocomplete="off"
                  class="flex-1 text-xs border border-gray-300 rounded-lg px-3 py-2 focus:ring-1 focus:ring-orange-400 focus:border-orange-400 outline-none"
                />
                <button
                  type="submit"
                  class="px-3.5 py-2 bg-orange-500 hover:bg-orange-600 text-white text-xs font-bold rounded-lg transition shadow-sm"
                >
                  Send
                </button>
              </form>
            <% else %>
              <div class="flex-1 flex items-center justify-center text-sm text-gray-400">
                Select a conversation
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("select_thread", %{"order-id" => order_id}, socket) do
    # order-id comes from the browser, so check it.
    if Udo.Messages.can_access_order?(socket.assigns.current_user, order_id) do
      {:noreply,
       socket
       |> assign(:active_order_id, order_id)
       |> assign(:chat_header, chat_header(order_id, socket.assigns.current_user))
       |> assign(:chat_messages, Udo.Messages.list_messages(order_id))
       |> tap(fn _ -> Udo.Messages.mark_read(order_id, socket.assigns.current_user) end)
       |> assign(:message_input, "")
       |> update(:threads, &mark_read(&1, order_id))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("close_thread", _params, socket) do
    {:noreply,
     assign(socket, active_order_id: nil, chat_header: nil, chat_messages: [], message_input: "")}
  end

  def handle_event("update_message_input", %{"body" => body}, socket) do
    {:noreply,
     socket
     |> assign(:message_input, body)
     |> maybe_broadcast_typing(body)}
  end

  def handle_event("send_message", %{"body" => body}, socket) do
    trimmed_body = String.trim(body)
    order_id = socket.assigns.active_order_id

    if trimmed_body != "" and order_id do
      case Udo.Messages.create_message(%{
             "order_id" => order_id,
             "sender_id" => socket.assigns.current_user.id,
             "sender_role" => Udo.Messages.role_for(socket.assigns.current_user, order_id),
             "body" => trimmed_body
           }) do
        # The broadcast comes back through handle_info and appends it.
        {:ok, _message} -> {:noreply, assign(socket, :message_input, "")}
        {:error, _changeset} -> {:noreply, put_flash(socket, :error, "Message not sent.")}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:new_message, msg}, socket) do
    active? = msg.order_id == socket.assigns.active_order_id
    mine? = msg.sender_id == socket.assigns.current_user.id

    socket =
      socket
      |> update(:threads, &upsert_thread(&1, msg, not active? and not mine?))
      |> then(fn s -> if mine?, do: s, else: clear_typing(s, msg.order_id) end)

    socket =
      if active?, do: update(socket, :chat_messages, &(&1 ++ [msg])), else: socket

    if active? and not mine?, do: Udo.Messages.mark_read(msg.order_id, socket.assigns.current_user)

    # A (new) driver replying changes the name the customer sees in the header.
    socket =
      if active? and msg.sender_role == "driver",
        do: assign(socket, :chat_header, chat_header(msg.order_id, socket.assigns.current_user)),
        else: socket

    {:noreply, socket}
  end

  def handle_info({:typing, %{order_id: order_id, user_id: user_id, role: role}}, socket) do
    if user_id == socket.assigns.current_user.id do
      {:noreply, socket}
    else
      socket = clear_typing(socket, order_id)
      timer = Process.send_after(self(), {:clear_typing, order_id}, 3000)
      {:noreply, update(socket, :typing_by_order, &Map.put(&1, order_id, {role, timer}))}
    end
  end

  def handle_info({:clear_typing, order_id}, socket) do
    {:noreply, update(socket, :typing_by_order, &Map.delete(&1, order_id))}
  end

  # Someone claimed the order: drop it unless this provider is the shopper.
  def handle_info({:chat_revoke, order_id}, socket) do
    if Udo.Messages.can_access_order?(socket.assigns.current_user, order_id) do
      {:noreply, socket}
    else
      socket = update(socket, :threads, &Enum.reject(&1, fn t -> t.order_id == order_id end))

      socket =
        if socket.assigns.active_order_id == order_id,
          do:
            socket
            |> assign(active_order_id: nil, chat_header: nil, chat_messages: [], message_input: "")
            |> put_flash(:info, "This order was claimed by another shopper."),
          else: socket

      {:noreply, socket}
    end
  end

  def handle_info({:read, _read}, socket), do: {:noreply, socket}

  # The sender sees "Played" under their voice message.
  def handle_info({:played, %{order_id: order_id, message_id: id, at: at}}, socket) do
    if order_id == socket.assigns.active_order_id do
      messages = Enum.map(socket.assigns.chat_messages, &if(&1.id == id, do: %{&1 | played_at: at}, else: &1))
      {:noreply, assign(socket, :chat_messages, messages)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:chat_closed, _closed}, socket), do: {:noreply, socket}

  # --- helpers ---

  # 7000 → "0:07"
  defp voice_length(ms) when is_integer(ms) do
    s = div(ms + 500, 1000)
    "#{div(s, 60)}:#{s |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp voice_length(_ms), do: ""

  defp clear_typing(socket, order_id) do
    case socket.assigns.typing_by_order[order_id] do
      {_role, timer} -> Process.cancel_timer(timer)
      nil -> :ok
    end

    update(socket, :typing_by_order, &Map.delete(&1, order_id))
  end

  # Tell the customer we're typing, at most once every 2s.
  defp maybe_broadcast_typing(socket, body) do
    now = System.system_time(:millisecond)
    order_id = socket.assigns.active_order_id

    if (String.trim(body) != "" and order_id) && now - socket.assigns.last_typing_sent_at > 2000 do
      Udo.Messages.broadcast_typing(order_id, socket.assigns.current_user.id, "driver")
      assign(socket, :last_typing_sent_at, now)
    else
      socket
    end
  end

  # Move the thread to the top with the new last message (loads the order only for a new thread).
  defp upsert_thread(threads, msg, unread) do
    {existing, rest} = Enum.split_with(threads, &(&1.order_id == msg.order_id))

    thread =
      case existing do
        [t | _] ->
          %{
            t
            | last_body: Udo.Messages.preview_body(msg),
              last_sender_role: msg.sender_role,
              last_at: msg.inserted_at
          }

        [] ->
          Udo.Messages.thread_for_message(msg)
      end

    [Map.put(thread, :unread, unread) | rest]
  end

  defp mark_read(threads, order_id) do
    Enum.map(threads, fn t -> if t.order_id == order_id, do: %{t | unread: false}, else: t end)
  end

  # "Casey - UDO-A1B2C3": the other side's first name, then the order number (same as the apps).
  defp chat_header(order_id, user) do
    case Udo.Repo.get(Udo.Orders.Order, order_id) do
      nil ->
        nil

      order ->
        names = Udo.Messages.chat_names(order)

        name =
          if names.customer_id == user.id,
            do: names.driver_name || "Driver",
            else: names.customer_name || "Customer"

        "#{name} - #{names.order_number}"
    end
  end

  defp thread_title(%{order_number: number}) when is_binary(number), do: number
  defp thread_title(%{order_id: order_id}), do: "Order #{String.slice(order_id, 0, 8)}"

  defp sender_label(msg, current_user) do
    cond do
      msg.sender_id == current_user.id -> "You"
      msg.sender_role == "customer" -> "Customer"
      msg.sender_role == "driver" -> "Provider"
      true -> "System"
    end
  end

  defp typing_label({"customer", _}), do: "Customer"
  defp typing_label(_), do: "Provider"
end
