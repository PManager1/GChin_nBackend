defmodule UdoWeb.Api.PaymentErrors do
  @moduledoc "JSON for payment refusals at checkout. The app shows `message` as is."

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  def handles?(:payment_required), do: true
  def handles?(:payment_user_mismatch), do: true
  def handles?({:payment_not_authorized, _status}), do: true
  def handles?({:payment_amount_mismatch, _held, _expected}), do: true
  def handles?({:payment_unavailable, _reason}), do: true
  def handles?(:cart_not_found), do: true
  def handles?(:cart_changed), do: true
  def handles?({:items_unavailable, _items}), do: true
  def handles?(:update_app), do: true
  def handles?(:address_changed), do: true
  def handles?(:no_address), do: true
  def handles?(:bad_address), do: true
  def handles?(:nothing_to_tax), do: true
  def handles?(:tax_unavailable), do: true
  def handles?(:hold_without_tax), do: true
  def handles?(:too_many_tax_checks), do: true
  def handles?({:price_changed, _price}), do: true
  def handles?(_), do: false

  def render(conn, {:items_unavailable, items} = reason) do
    {status, code, message} = describe(reason)

    conn
    |> put_status(status)
    |> json(%{error: code, message: message, items: Enum.map(items, &%{cartItemId: &1.cart_item_id, name: &1.name})})
  end

  # The tax the app showed isn't Stripe's anymore: the new price comes with it, so the app shows
  # it (and sends the new taxQuote with the next hold) without another quote.
  def render(conn, {:price_changed, price}) do
    conn
    |> put_status(409)
    |> json(Map.merge(%{error: "price_changed", message: "Tax was updated. Please check the total and pay again."}, quote_json(price)))
  end

  def render(conn, reason) do
    {status, code, message} = describe(reason)
    conn |> put_status(status) |> json(%{error: code, message: message})
  end

  @doc "A server price with Stripe's tax, as the apps read it (POST /payments/quote and `price_changed`)."
  def quote_json(price) do
    %{subtotal: Udo.Money.to_string(price.subtotal), deliveryFee: Udo.Money.to_string(price.delivery_fee),
      serviceFee: Udo.Money.to_string(price.service_fee), tax: Udo.Money.to_string(price.tax),
      taxCents: price.tax_result.tax_cents, total: Udo.Money.to_string(price.total), taxQuote: price[:tax_quote]}
  end

  @doc "The customer-facing sentence for a refusal (the web checkout pages show the same words)."
  def message(reason), do: reason |> describe() |> elem(2)

  defp describe(:payment_required),
    do: {402, "payment_required", "Add a card to place this order."}

  defp describe({:payment_not_authorized, _}),
    do: {402, "payment_not_authorized", "Your card wasn't authorized. Try again or use another card."}

  defp describe({:payment_amount_mismatch, _, _}),
    do: {409, "payment_amount_mismatch", "Your order changed. Please review it and pay again."}

  defp describe(:payment_user_mismatch),
    do: {403, "payment_user_mismatch", "This payment belongs to another account."}

  defp describe(:cart_not_found),
    do: {404, "cart_not_found", "We couldn't find your cart. Please refresh it and check out again."}

  defp describe(:cart_changed),
    do: {409, "cart_changed",
         "Your cart changed (items, quantities or prices) while you were paying. Your card wasn't charged. Please review your cart and check out again."}

  defp describe({:items_unavailable, items}),
    do: {409, "items_unavailable",
         "Some items are no longer available: #{Enum.map_join(items, ", ", & &1.name)}. Please remove them and check out again."}

  # An old app build would show lower fees than the server charges (Checkout.start/4).
  defp describe(:update_app),
    do: {426, "update_app", "Please update #{Udo.SiteVariables.company_name()} to check out. Prices have changed since this version."}

  # The order's address isn't the one the hold was priced for (Checkout.place_order/3).
  defp describe(:address_changed),
    do: {409, "address_changed", "Your delivery address changed. Your card wasn't charged. Please check out again."}

  # Tax always comes from Stripe (Udo.Payments.calculate_tax/3). These refuse the hold and the
  # order: nothing is held on the card and no order is created.

  # No address with a state and ZIP to tax at: the customer fixes it.
  defp describe(:no_address),
    do: {422, "no_address", "Add your full delivery address (street, city, state and ZIP) to check out."}

  # An empty basket has nothing to tax.
  defp describe(:nothing_to_tax),
    do: {409, "nothing_to_tax", "Your cart is empty. Add something and check out again."}

  # Stripe Tax can't place the address: the customer fixes it.
  defp describe(:bad_address),
    do: {422, "bad_address", "We can't find that address for tax. Please check it and try again."}

  # Stripe Tax is down or slow: no hold was made, nothing was charged.
  defp describe(:tax_unavailable),
    do: {503, "tax_unavailable", "We can't calculate tax right now. Please try again in a minute."}

  # Too many tax checks for this customer this hour (each one is a billed Stripe call).
  defp describe(:too_many_tax_checks),
    do: {429, "too_many_tax_checks", "Please wait a few minutes and try again."}

  # The card hold carries no Stripe tax (made before Stripe Tax, or broken): it was released.
  defp describe(:hold_without_tax),
    do: {409, "checkout_again", "We couldn't place this order and your card wasn't charged. Please check out again."}

  defp describe({:payment_unavailable, _}),
    do: {503, "payment_unavailable", "Payments are unavailable right now. Please try again shortly."}
end
