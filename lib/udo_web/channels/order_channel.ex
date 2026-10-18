defmodule UdoWeb.OrderChannel do
  @moduledoc """
  Live picking for one order: `"order:<order_id>"`.

  Who may join: the order's customer, the shopper holding it, or any provider
  while nobody has claimed it (preview). The join reply is the order as that
  person sees it (`UdoWeb.Api.PickingJSON`); after that every change arrives as
  `"order_updated"` with the whole order and its `rev` (ignore anything older).

  The role is checked again on every event, so a provider who was previewing
  gets `"access_ended"` once someone else claims the order, and a released
  shopper gets it too; the channel then closes.

  Client → server: `"ping"` (shopper, while the picking screen is open).

  Live location (`Udo.Tracking`), only while the order is out for delivery:

    * shopper → server `"location"` `%{lat, lng, accuracy, heading?, speed?, client_at?}`.
      Replies `:ok`, `{:ok, %{tracking: false}}` (not out for delivery yet), or
      `{:ok, %{dropped: "accuracy" | "invalid" | "throttle"}}`; non-shoppers get
      `{:error, %{reason: "forbidden"}}`. At most one point every 2s goes out.
    * server → customer `"worker_location"` `%{lat, lng, accuracy, heading, speed, at}`;
      on join, the current shopper's last saved point (if any)
    * server → everyone `"tracking_ended"` `%{reason: "completed" | "cancelled" | "released"}`

  Offers, `"offers:lobby"` (providers only; the apps join while their Online switch is on):
  the join reply is `%{offers: [offer]}`, the offers still open (none while the worker is busy
  with an order, `Udo.Orders.busy?/1`, and none they declined, `Udo.Orders.declined?/2`); then each new or re-sent
  order arrives as `"offer"` (`Udo.Orders.offer/1`), and `"offer_taken"`
  `%{offer_id, reason: "claimed" | "cancelled"}` closes it. Accepting is the normal claim.

  Selfies (`Udo.Orders.Selfie`): a worker who needs one can't join (`"selfie_required"`),
  unless they're busy with an order (then they join with no offers, so a reconnect never
  breaks a delivery). When an admin asks for one, the worker's lobby gets `"selfie_required"`
  `%{reason}` and no more offers; a free worker's channel then closes.
  """
  use Phoenix.Channel

  alias Udo.{Picking, Repo, Tracking}
  alias Udo.Orders.{Order, Status}
  alias UdoWeb.Api.PickingJSON

  @impl true
  def join("offers:lobby", _payload, socket) do
    if Udo.Messages.provider?(socket.assigns.current_user) do
      # Subscribe before reading, so no offer can fall between the two.
      Udo.Orders.subscribe_offers()
      # FIX: mock orders go only to testers.
      tester? = Udo.Admin.AdminUsers.tester?(socket.assigns.current_user)
      # A worker busy with an order gets no offers, and none they declined (✕) in the last
      # 15 minutes. New ones are skipped in handle_info the same way.
      me = socket.assigns.current_user.id
      busy? = Udo.Orders.busy?(me)
      selfie = Udo.Orders.Selfie.needed(me, :reconnect)

      cond do
        selfie != nil and not busy? ->
          {:error, %{reason: "selfie_required"}}

        true ->
          offers =
            if busy? or selfie != nil,
              do: [],
              else: Enum.filter(Udo.Orders.open_offers_for(me), &(tester? or not &1.mock))

          {:ok, %{offers: offers}, assign(socket, role: :offers, tester?: tester?, selfie_needed: selfie != nil)}
      end
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  def join("order:" <> order_id, _payload, socket) do
    user = socket.assigns.current_user
    provider? = Udo.Messages.provider?(user)

    with {:ok, uuid} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, uuid),
         role when not is_nil(role) <- role(user, provider?, order) do
      # Subscribe before reading, so no change can fall between the two;
      # the client drops anything with an older rev.
      Picking.subscribe(order.id)
      Tracking.subscribe(order.id)
      order = Repo.get!(Order, order.id)
      if role == :worker, do: Picking.touch(order.id, user)
      if role == :customer and Tracking.tracked?(order.status), do: send(self(), :after_join)

      socket =
        assign(socket,
          order_id: order.id,
          provider?: provider?,
          role: role,
          order_status: order.status,
          shopper_id: order.shopper_id,
          last_live_at: nil,
          last_logged_at: if(role == :worker, do: Tracking.last_logged_at(order.id))
        )

      {:ok, PickingJSON.order(order, role), socket}
    else
      _ -> {:error, %{reason: "unauthorized"}}
    end
  end

  @impl true
  def handle_in("ping", _payload, socket) do
    if socket.assigns.role == :worker, do: Picking.touch(socket.assigns.order_id, socket.assigns.current_user)
    {:reply, :ok, socket}
  end

  def handle_in("location", _payload, %{assigns: %{role: role}} = socket) when role != :worker do
    {:reply, {:error, %{reason: "forbidden"}}, socket}
  end

  def handle_in("location", payload, socket) do
    now = DateTime.utc_now()

    with {:ok, point} <- Tracking.validate_point(payload, now),
         true <- Tracking.tracked?(socket.assigns.order_status) || :not_tracked,
         true <- live_due?(socket.assigns.last_live_at, now) || :throttle do
      Tracking.broadcast(socket.assigns.order_id, point)
      socket = assign(socket, :last_live_at, now)

      case Tracking.maybe_log(socket.assigns.order_id, socket.assigns.current_user.id, point, socket.assigns.last_logged_at) do
        {:logged, at} -> {:reply, :ok, assign(socket, :last_logged_at, at)}
        :skipped -> {:reply, :ok, socket}
        {:ended, status} -> {:reply, {:ok, %{tracking: false}}, assign(socket, :order_status, status)}
      end
    else
      {:error, reason} -> {:reply, {:ok, %{dropped: reason}}, socket}
      :not_tracked -> {:reply, {:ok, %{tracking: false}}, socket}
      :throttle -> {:reply, {:ok, %{dropped: "throttle"}}, socket}
    end
  end

  defp live_due?(nil, _now), do: true
  defp live_due?(last, now), do: DateTime.diff(now, last, :millisecond) >= Tracking.min_live_interval_ms()

  @impl true
  def handle_info({:offer, offer}, socket) do
    # FIX: mock orders go only to testers.
    me = socket.assigns.current_user.id

    if not socket.assigns.selfie_needed and (socket.assigns.tester? or not offer.mock) and not Udo.Orders.busy?(me) and
         not Udo.Orders.declined?(offer.offer_id, me),
       do: push(socket, "offer", offer)
    {:noreply, socket}
  end

  # An admin asked this worker for a selfie: no more offers. A free worker's lobby closes (they
  # were set offline); a busy one stays joined until the order leaves them.
  def handle_info({:selfie_required, user_id}, socket) do
    me = socket.assigns.current_user.id

    cond do
      user_id != me ->
        {:noreply, socket}

      Udo.Orders.busy?(me) ->
        push(socket, "selfie_required", %{reason: "requested"})
        {:noreply, assign(socket, :selfie_needed, true)}

      true ->
        push(socket, "selfie_required", %{reason: "requested"})
        {:stop, :normal, assign(socket, :selfie_needed, true)}
    end
  end

  def handle_info({:offer_taken, taken}, socket) do
    push(socket, "offer_taken", taken)
    {:noreply, socket}
  end

  def handle_info(:after_join, socket) do
    case Tracking.last_point(socket.assigns.order_id, socket.assigns.shopper_id) do
      nil -> :ok
      point -> push(socket, "worker_location", point)
    end

    {:noreply, socket}
  end

  # Only the customer watches the dot; the shopper's own socket skips it.
  def handle_info({:worker_location, point}, socket) do
    if socket.assigns.role == :customer, do: push(socket, "worker_location", point)
    {:noreply, socket}
  end

  def handle_info({:tracking_ended, reason}, socket) do
    push(socket, "tracking_ended", %{reason: reason})
    {:noreply, socket}
  end

  def handle_info({:picking_event, %{order: order}}, socket) do
    socket = assign(socket, order_status: order.status, shopper_id: order.shopper_id)

    case {socket.assigns.role, role(socket.assigns.current_user, socket.assigns.provider?, order)} do
      # The shopper no longer holds it (gave it back, released, reassigned).
      {:worker, role} when role != :worker ->
        end_access(socket, "released", order)

      {_was, nil} ->
        end_access(socket, "claimed", order)

      {_was, role} ->
        push(socket, "order_updated", PickingJSON.order(order, role))
        {:noreply, assign(socket, :role, role)}
    end
  end

  defp end_access(socket, reason, order) do
    push(socket, "access_ended", %{reason: reason, rev: order.rev})
    {:stop, :normal, socket}
  end

  defp role(user, provider?, %Order{} = order) do
    cond do
      # Shopper first: someone shopping their own order (a tester's mock order) gets the worker view.
      order.shopper_id == user.id -> :worker
      order.user_id == user.id -> :customer
      provider? and is_nil(order.shopper_id) and Status.claimable?(order.status) -> :preview
      true -> nil
    end
  end
end
