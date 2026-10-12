defmodule UdoWeb.Api.PaymentController do
  @moduledoc """
  POST /api/v1/payments/intents: hold the card for a checkout.

  Takes the same body as POST /api/v1/orders (without `paymentIntentId`). The
  server prices it, holds total + buffer, and returns what PaymentSheet needs.
  After the card is confirmed, POST /api/v1/orders with `paymentIntentId`.

  Optional `Idempotency-Key` header: retrying the same request with the same key
  returns the same hold. Old app builds send none.
  """
  use UdoWeb, :controller

  alias Udo.Payments.Checkout
  alias UdoWeb.Api.OrderParams

  @doc """
  POST /api/v1/payments/quote: the server's price for this checkout, with Stripe's tax, before
  anything is held. Same body as the hold. The app shows `tax` and `total`, and sends
  `taxCents` back as `shownTaxCents` (and `taxQuote` as is) with the hold. Billed per Stripe
  call: 20 an hour per user (429), and an hourly cap on all quotes (503).
  """
  def quote(conn, params) do
    case Checkout.quote(conn.assigns.current_user, OrderParams.from_request(params)) do
      {:ok, price} -> json(conn, UdoWeb.Api.PaymentErrors.quote_json(price))
      {:error, reason} -> refusal(conn, reason)
    end
  end

  def create_intent(conn, params) do
    key = conn |> get_req_header("idempotency-key") |> List.first()

    case Checkout.start(conn.assigns.current_user, OrderParams.from_request(params), %{}, idempotency_key: key) do
      {:ok, hold} ->
        json(conn, %{
          paymentIntentId: hold.payment_intent_id,
          clientSecret: hold.client_secret,
          publishableKey: hold.publishable_key,
          total: hold.total,
          holdAmount: hold.hold_amount,
          message: "We'll hold up to $#{hold.hold_amount} on your card. You're only charged for what we deliver."
        })

      {:error, reason} ->
        refusal(conn, reason)
    end
  end

  # A changed, missing or partly unavailable cart: the app refreshes it. An old build (it would
  # show its own fees or tax): asked to update. Tax: fix the address, try again, or show the new
  # price (no hold was made). Paused: the "We're paused" sheet the apps already know.
  defp refusal(conn, :paused), do: UdoWeb.Api.ServiceAreaErrors.render(conn, :paused)

  defp refusal(conn, reason) do
    if UdoWeb.Api.PaymentErrors.handles?(reason) and not match?({:payment_unavailable, _}, reason) do
      UdoWeb.Api.PaymentErrors.render(conn, reason)
    else
      conn
      |> put_status(:service_unavailable)
      |> json(%{error: "payment_unavailable", message: "Payments are unavailable right now. Please try again shortly.",
                detail: inspect(reason)})
    end
  end

  @doc "GET /api/v1/payments/config: the key the apps make cards with, so they match the server's Stripe account."
  def config(conn, _params) do
    case Udo.Payments.publishable_key() do
      nil -> unavailable(conn)
      key -> json(conn, %{publishableKey: key})
    end
  end

  # Saved card (one per user). Same shapes the Go backend served, so old builds work unchanged.

  @doc "GET /api/v1/stripe/payment-method"
  def saved_card(conn, _params) do
    case Udo.Payments.saved_card(conn.assigns.current_user.id) do
      nil -> json(conn, %{hasPaymentMethod: false, paymentMethod: nil})
      card -> json(conn, %{hasPaymentMethod: true, paymentMethod: card})
    end
  end

  @doc "POST /api/v1/stripe/attach-payment-method `{paymentMethodId}`: returns the saved card."
  def attach_card(conn, params) do
    case Udo.Payments.save_card(conn.assigns.current_user.id, params["paymentMethodId"]) do
      {:ok, card} ->
        json(conn, card)

      {:error, reason} when reason in [:invalid_payment_method, :not_found] ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "That card couldn't be saved. Please enter it again."})

      {:error, {:declined, message}} ->
        conn |> put_status(:payment_required) |> json(%{error: message || "Your card was declined."})

      {:error, _reason} ->
        unavailable(conn)
    end
  end

  @doc "DELETE /api/v1/stripe/payment-method"
  def delete_card(conn, _params) do
    case Udo.Payments.delete_card(conn.assigns.current_user.id) do
      :ok -> json(conn, %{deleted: true})
      {:error, _reason} -> unavailable(conn)
    end
  end

  defp unavailable(conn) do
    conn
    |> put_status(:service_unavailable)
    |> json(%{error: "Payments are unavailable right now. Please try again shortly."})
  end
end
