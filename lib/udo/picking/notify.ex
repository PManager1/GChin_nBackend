defmodule Udo.Picking.Notify do
  @moduledoc """
  Pushes to the customer (customer app) as their order moves. Each carries
  `%{"type" => "order", "order_id" => id}` so a tap opens order tracking.

  Sent after commit from `Udo.Picking`, in the background, and only when push
  keys are configured (see `Udo.Push.notify_user/5`). Chat messages push on
  their own (`Udo.Messages`).
  """

  alias Udo.{Messages, Repo}
  alias Udo.Orders.Order

  def order_event(%Order{} = order, kind) do
    case message(order, kind, shopper_name(order)) do
      nil -> :ok
      {title, body} -> push(order, title, body)
    end
  end

  @doc "The shopper offered a replacement: the customer has a couple of minutes to answer."
  def replacement(%Order{} = order, item) do
    sub = get_in(item, ["substitute", "name"]) || "another item"

    push(
      order,
      "Replacement needs your OK",
      "#{shopper_name(order)} suggests #{sub} instead of #{item["name"]}. Reply within 2 minutes."
    )
  end

  @doc "Title and body for an order event, or nil when the customer isn't told."
  def message(order, kind, shopper)

  def message(_order, :claimed, shopper), do: {"#{shopper} is shopping your order", "Follow along and approve any replacements."}

  def message(_order, :released, _shopper),
    do: {"Finding you a new shopper", "Your shopper had to step away. We'll let you know when someone picks up your order."}

  def message(%Order{status: "picked"}, :completed, shopper), do: {"Your order is picked", "#{shopper} is checking out."}

  def message(%Order{status: "cancelled"}, :completed, _shopper),
    do: {"Order cancelled", "None of your items were available. Your card wasn't charged."}

  def message(_order, :in_transit, shopper), do: {"On the way", "#{shopper} is heading to you with your order."}
  def message(_order, :delivered, _shopper), do: {"Delivered", "Your order has arrived. Enjoy!"}

  def message(%Order{status: "cancelled", cancelled_by: by}, :cancelled, _shopper) when by != "customer",
    do: {"Order cancelled", "Your order was cancelled and the hold on your card was released."}

  def message(_order, _kind, _shopper), do: nil

  defp shopper_name(%Order{shopper_id: nil}), do: "Your shopper"

  defp shopper_name(%Order{shopper_id: id}),
    do: Messages.display_name(Repo.get(Udo.Accounts.Profile, id)) || "Your shopper"

  defp push(order, title, body) do
    Udo.Push.notify_user(order.user_id, "udo", title, body, %{"type" => "order", "order_id" => order.id})
  end
end
