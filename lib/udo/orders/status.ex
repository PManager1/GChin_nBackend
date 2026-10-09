defmodule Udo.Orders.Status do
  @moduledoc """
  Order status vocabulary. The single source of truth for order and allowed moves.

      pending(0) → placed / confirmed / accepted(1) → picking(2) → picked(3) → in_transit(4) → completed(5)

  `cancelled` is terminal and has no rank, so never compare ranks against it;
  use the allow-lists below.
  """

  @ranks %{
    "pending" => 0,
    "placed" => 1,
    "confirmed" => 1,
    "accepted" => 1,
    "picking" => 2,
    "picked" => 3,
    "in_transit" => 4,
    "completed" => 5
  }

  @claimable ~w(pending placed confirmed accepted)

  def rank(status), do: Map.get(@ranks, normalize(status))

  def claimable_statuses, do: @claimable

  @doc "A worker may claim the order."
  def claimable?(status), do: normalize(status) in @claimable

  @doc "Items may be picked."
  def pickable?(status), do: normalize(status) == "picking"

  def cancelled?(status), do: normalize(status) == "cancelled"

  def terminal?(status), do: normalize(status) in ~w(cancelled completed)

  @doc "The shopper has the goods and is heading to the customer: the customer sees them live."
  def out_for_delivery?(status), do: normalize(status) in ~w(picked in_transit)

  @doc """
  Whether `from → to` is allowed. Ranks only go up; the one way down is
  `picking → confirmed` when a shopper is released. Anything non-terminal may be
  cancelled (who may cancel is decided in `Udo.Picking`).
  """
  def advance?(from, to) do
    from = normalize(from)
    to = normalize(to)

    cond do
      from == to -> true
      terminal?(from) -> false
      to == "cancelled" -> true
      from == "picking" and to == "confirmed" -> true
      is_nil(rank(from)) or is_nil(rank(to)) -> false
      true -> rank(to) > rank(from)
    end
  end

  @doc "Customer-facing label. Unknown statuses read as \"In progress\"."
  def label(status) do
    case normalize(status) do
      "pending" -> "Pending"
      "placed" -> "Placed"
      s when s in ["confirmed", "accepted"] -> "Confirmed"
      "picking" -> "Shopping"
      "picked" -> "Picked"
      "in_transit" -> "On the way"
      "completed" -> "Delivered"
      "cancelled" -> "Cancelled"
      _ -> "In progress"
    end
  end

  defp normalize(nil), do: "pending"
  defp normalize(status), do: status |> to_string() |> String.downcase()
end
