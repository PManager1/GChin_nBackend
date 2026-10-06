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
  """
  use Phoenix.Channel

  alias Udo.{Picking, Repo}
  alias Udo.Orders.{Order, Status}
  alias UdoWeb.Api.PickingJSON

  @impl true
  def join("order:" <> order_id, _payload, socket) do
    user = socket.assigns.current_user
    provider? = Udo.Messages.provider?(user)

    with {:ok, uuid} <- Ecto.UUID.cast(order_id),
         %Order{} = order <- Repo.get(Order, uuid),
         role when not is_nil(role) <- role(user, provider?, order) do
      # Subscribe before reading, so no change can fall between the two;
      # the client drops anything with an older rev.
      Picking.subscribe(order.id)
      order = Repo.get!(Order, order.id)
      if role == :worker, do: Picking.touch(order.id, user)

      socket = assign(socket, order_id: order.id, provider?: provider?, role: role)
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

  @impl true
  def handle_info({:picking_event, %{order: order}}, socket) do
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
      order.user_id == user.id -> :customer
      order.shopper_id == user.id -> :worker
      provider? and is_nil(order.shopper_id) and Status.claimable?(order.status) -> :preview
      true -> nil
    end
  end
end
