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

      # A changed, missing or partly unavailable cart: the app refreshes it.
      {:error, reason} when reason in [:cart_not_found, :cart_changed] or elem(reason, 0) == :items_unavailable ->
        UdoWeb.Api.PaymentErrors.render(conn, reason)

      {:error, reason} ->
        conn
        |> put_status(:service_unavailable)
        |> json(%{error: "payment_unavailable", message: "Payments are unavailable right now. Please try again shortly.",
                  detail: inspect(reason)})
    end
  end
end
