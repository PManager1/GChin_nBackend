defmodule Udo.Picking.Totals do
  @moduledoc """
  Order money from the item lines, in Decimal.

  Each line is rounded to cents; the subtotal is the sum of lines; tax is
  `round(subtotal × rate, 2)` on the whole subtotal. Delivery fee, service fee
  and tip are fixed amounts from the order row.

  Before the first claim the order is still the customer's cart, so edits
  rewrite `subtotal/tax/total_amount`. From the first claim on only
  `estimated_total` moves; the final numbers are written at complete.
  """

  alias Udo.Money

  @doc "Shared with checkout so both compute tax the same way."
  def tax_rate, do: Application.get_env(:udo, :tax_rate, "0.08") |> Decimal.new()

  def tax(subtotal), do: Decimal.mult(Money.new(subtotal), tax_rate()) |> Money.round()

  @doc "What the line costs in its current pick state."
  def line_total(item) do
    qty = item["qty"] || 0
    unit_price = item["unit_price"] || item["price"]

    case item["pick_status"] do
      s when s in ["removed", "out_of_stock"] ->
        Money.zero()

      "replaced" ->
        sub = item["substitute"] || %{}
        amount = if sub["sold_by_weight"], do: item["weight"], else: item["quantity_picked"] || qty
        Money.mult(sub["unit_price"], amount)

      "short" ->
        Money.mult(unit_price, item["quantity_picked"] || 0)

      "found" ->
        if item["sold_by_weight"] && item["weight"],
          do: Money.mult(unit_price, item["weight"]),
          else: Money.mult(unit_price, item["quantity_picked"] || qty)

      # pending, picking, replacement_pending: still the requested line
      _ ->
        Money.mult(unit_price, qty)
    end
  end

  @doc """
  Returns `{items, attrs}`: items with fresh `line_total`s, and the order
  fields to write.
  """
  def apply(order, items) do
    items = Enum.map(items, &Map.put(&1, "line_total", Money.to_string(line_total(&1))))
    subtotal = items |> Enum.map(& &1["line_total"]) |> Money.sum()
    tax = tax(subtotal)

    total =
      Money.sum([subtotal, tax, order.delivery_fee, order.service_fee, order.tip])

    attrs =
      if is_nil(order.claimed_at) do
        %{
          estimated_total: total,
          subtotal: subtotal,
          tax: tax,
          total_amount: total,
          item_count: items |> Enum.map(& &1["qty"]) |> Enum.sum()
        }
      else
        %{estimated_total: total}
      end

    {items, attrs}
  end

  @doc "The order's money as strings, for `checkout_totals` and adjustments."
  def snapshot(order) do
    %{
      "subtotal" => Money.to_string(order.subtotal),
      "tax" => Money.to_string(order.tax),
      "delivery_fee" => Money.to_string(order.delivery_fee),
      "service_fee" => Money.to_string(order.service_fee),
      "tip" => Money.to_string(order.tip),
      "total_amount" => Money.to_string(order.total_amount)
    }
  end
end
