defmodule UdoWeb.Api.StripeWebhookController do
  @moduledoc "POST /api/v1/stripe/webhook. Signed by Stripe (STRIPE_WEBHOOK_SECRET)."
  use UdoWeb, :controller

  require Logger

  alias Udo.Payments.Webhook

  def create(conn, _params) do
    secret = Application.get_env(:udo, :stripe, [])[:webhook_secret]
    signature = conn |> get_req_header("stripe-signature") |> List.first()

    case Webhook.verify(conn.private[:raw_body] || "", signature, secret) do
      {:ok, event} ->
        Webhook.handle(event)
        json(conn, %{received: true})

      {:error, :invalid_signature} ->
        Logger.warning("[stripe] webhook with a bad signature refused")
        conn |> put_status(:bad_request) |> json(%{error: "invalid_signature"})
    end
  end
end
