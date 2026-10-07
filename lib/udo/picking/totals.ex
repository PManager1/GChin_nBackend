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
        amount = if sub["sold_by_weight"], do: item["weight"] || qty, else: item["quantity_picked"] || qty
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
    items = Enum.map(items, &put_line_money/1)
    {subtotal, tax, total} = sum(order, items)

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

  @doc """
  The most this basket can cost: every pending replacement priced as if the
  customer approves it. The card hold must cover this.
  """
  def max_total(order, items) do
    {_subtotal, _tax, total} = sum(order, Enum.map(items, &(&1 |> as_if_approved() |> put_line_money())))
    total
  end

  @doc "Final subtotal, tax and total from the picked lines (written at complete)."
  def final(order, items) do
    {subtotal, tax, total} = sum(order, Enum.map(items, &put_line_money/1))
    %{subtotal: subtotal, tax: tax, total_amount: total, estimated_total: total}
  end

  defp as_if_approved(%{"pick_status" => "replacement_pending"} = item), do: Map.put(item, "pick_status", "replaced")
  defp as_if_approved(item), do: item

  defp sum(order, items) do
    subtotal = items |> Enum.map(& &1["line_total"]) |> Money.sum()
    tax = tax(subtotal)
    {subtotal, tax, Money.sum([subtotal, tax, order.delivery_fee, order.service_fee, order.tip])}
  end

  # line_total for every line; price_diff (replacement − original) where there's a substitute.
  defp put_line_money(item) do
    item = Map.put(item, "line_total", Money.to_string(line_total(item)))

    case item["substitute"] do
      %{} ->
        as_replaced = line_total(Map.put(item, "pick_status", "replaced"))
        original = Money.mult(item["unit_price"] || item["price"], item["qty"] || 0)
        Map.put(item, "price_diff", Decimal.sub(as_replaced, original) |> Money.to_string())

      _ ->
        Map.delete(item, "price_diff")
    end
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
