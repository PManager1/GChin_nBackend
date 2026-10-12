defmodule Udo.Picking.Totals do
  @moduledoc """
  Order money from the item lines, in Decimal.

  Each line is rounded to cents; the subtotal is the sum of lines. Delivery fee,
  service fee and tip are fixed amounts from the order row.

  Tax while picking is an estimate (`estimate_tax/2`) from the order's own Stripe
  calculation, never a fixed rate. The real tax is a fresh Stripe calculation at
  "picked" (`final/3` takes it; `Udo.Picking` asks Stripe).

  Before the first claim the order is still the customer's cart, so edits
  rewrite `subtotal/tax/total_amount`. From the first claim on only
  `estimated_total` moves; the final numbers are written at complete.
  """

  require Logger

  alias Udo.Money

  @doc """
  The tax estimate for these lines, in dollars, from the order's saved Stripe calculation
  (`tax_details`):

    * each line at its own rate from Stripe (`line_taxes`, found by the line's `tax_ref`; a
      line Stripe didn't price uses the items' overall rate), plus the service and delivery
      fees' tax as Stripe gave it;
    * no line taxes (they couldn't be read): Stripe's tax ÷ the subtotal it was worked out on;
    * once "picked" has Stripe's final tax: that tax (the basket doesn't change after "picked");
    * a mock order: $0 (its stubbed calculation);
    * no Stripe calculation at all (placed before Stripe Tax): the tax already on the order,
      unchanged, until "picked" asks Stripe.

  Any other `source` raises: there is no default. Only for the estimated total and the
  card-hold check: what is charged always comes from Stripe.
  """
  def estimate_tax(order, items) do
    cents =
      case order.tax_details do
        %{"final_tax_cents" => final} when is_integer(final) -> final
        %{"source" => "mock"} -> 0
        %{"source" => "stripe", "line_taxes" => [_ | _] = taxes} = d -> by_line_checked(order, d, taxes, items)
        %{"source" => "stripe", "tax_cents" => tax, "subtotal_cents" => base} when base > 0 -> round(subtotal_cents(items) * tax / base)
        %{"source" => "stripe", "tax_cents" => 0} -> 0
        details when is_nil(details) or :erlang.map_get("source", details) == "legacy" -> Udo.Payments.cents(order.tax || 0)
        details -> raise ArgumentError, "order #{order.id} has tax details with no known source: #{inspect(Map.take(details, ["source"]))}"
      end

    Udo.Payments.cents_to_money(cents) |> Money.new()
  end

  # Stripe's line taxes must add up to its total; if they don't, the overall rate is used (and logged).
  defp by_line_checked(order, d, taxes, items) do
    lines_sum = taxes |> Enum.map(&(&1["tax_cents"] || 0)) |> Enum.sum()

    cond do
      lines_sum == d["tax_cents"] ->
        by_line(taxes, items)

      true ->
        Logger.warning("[tax] order #{order.order_number}: Stripe's line taxes (#{lines_sum}¢) don't add up to its total (#{d["tax_cents"]}¢); using the overall rate")
        overall_estimate(d, items)
    end
  end

  defp overall_estimate(%{"tax_cents" => tax, "subtotal_cents" => base}, items) when is_integer(tax) and is_integer(base) and base > 0,
    do: round(subtotal_cents(items) * tax / base)

  defp overall_estimate(%{"tax_cents" => tax}, _items) when is_integer(tax), do: tax
  defp overall_estimate(_d, _items), do: 0

  defp by_line(taxes, items) do
    by_ref = Map.new(taxes, &{&1["ref"], &1})
    fees = for ref <- ["service_fee", "delivery_fee"], t = by_ref[ref], do: t["tax_cents"] || 0
    item_taxes = Enum.filter(taxes, &String.starts_with?(to_string(&1["ref"]), "item-"))
    overall = rate(Enum.sum(Enum.map(item_taxes, &(&1["tax_cents"] || 0))), Enum.sum(Enum.map(item_taxes, &(&1["amount_cents"] || 0))))

    lines =
      Enum.map(items, fn item ->
        line_rate =
          case by_ref[item["tax_ref"]] do
            %{"tax_cents" => tax, "amount_cents" => amount} when amount > 0 -> tax / amount
            _ -> overall
          end

        round(Udo.Payments.cents(line_total(item)) * line_rate)
      end)

    Enum.sum(lines) + Enum.sum(fees)
  end

  defp rate(_tax, 0), do: 0
  defp rate(tax, amount), do: tax / amount

  defp subtotal_cents(items), do: items |> Enum.map(&Udo.Payments.cents(line_total(&1))) |> Enum.sum()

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

  @doc """
  Final subtotal and total from the picked lines and Stripe's tax for them (`tax`, dollars),
  written at "picked". Never computed here: the tax always comes from a Stripe calculation.
  """
  def final(order, items, tax) do
    items = Enum.map(items, &put_line_money/1)
    subtotal = items |> Enum.map(& &1["line_total"]) |> Money.sum()
    total = Money.sum([subtotal, tax, order.delivery_fee, order.service_fee, order.tip])
    %{subtotal: subtotal, tax: Money.new(tax), total_amount: total, estimated_total: total}
  end

  @doc "The picked lines with their money, as \"picked\" prices them (for Stripe's final calculation)."
  def final_lines(items), do: Enum.map(items, &put_line_money/1)

  defp as_if_approved(%{"pick_status" => "replacement_pending"} = item), do: Map.put(item, "pick_status", "replaced")
  defp as_if_approved(item), do: item

  defp sum(order, items) do
    subtotal = items |> Enum.map(& &1["line_total"]) |> Money.sum()
    tax = estimate_tax(order, items)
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
