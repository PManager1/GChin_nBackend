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

  alias Udo.Payments.{Checkout, Payouts}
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

      # Google/Apple account without a phone yet: the app shows the phone step, then retries.
      {:error, :phone_required} ->
        conn
        |> put_status(:conflict)
        |> json(%{error: "phone_required", message: "Add your phone number so your shopper can reach you."})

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

  # Worker payouts (Udo.Payments.Payouts). Providers only; the money moves server-side.

  @link_salt "payouts link"
  @link_max_age_s 3_600

  @doc "GET /api/v1/worker/earnings: earned (today, week, all time), Stripe balance, bank payouts, recent jobs."
  def earnings(conn, _params) do
    with_provider(conn, fn worker ->
      e = Payouts.earnings(worker.id)

      json(conn, %{
        payoutsReady: e.payouts_ready,
        hasAccount: e.has_account,
        waitingCents: e.waiting_cents,
        earned: %{todayCents: e.earned.today_cents, weekCents: e.earned.week_cents, allTimeCents: e.earned.all_time_cents},
        stripe: e.stripe && %{availableCents: e.stripe.available_cents, pendingCents: e.stripe.pending_cents},
        sentToBank: Enum.map(e.sent_to_bank, &%{id: &1.id, amountCents: &1.amount, status: &1.status, arrivalDate: &1.arrival_date}),
        jobs:
          Enum.map(e.jobs, fn j ->
            %{orderId: j.order_id, orderNumber: j.order_number, brandName: j.brand_name, finishedAt: j.finished_at,
              payCents: j.pay_cents, baseCents: j.base_cents, tipCents: j.tip_cents, statusLabel: j.status_label}
          end)
      })
    end)
  end

  @doc "POST /api/v1/worker/payouts/onboard: `{url}` of Stripe's page where the worker adds their bank."
  def onboard(conn, _params) do
    with_provider(conn, fn worker ->
      token = Phoenix.Token.sign(UdoWeb.Endpoint, @link_salt, worker.id)

      case Payouts.onboarding_link(worker.id, connect_url("refresh", token), connect_url("return", token)) do
        {:ok, url} -> json(conn, %{url: url})
        {:error, _reason} -> unavailable(conn)
      end
    end)
  end

  @doc "POST /api/v1/worker/payouts/dashboard: `{url}` of the worker's Stripe Express dashboard."
  def payouts_dashboard(conn, _params) do
    with_provider(conn, fn worker ->
      case Payouts.dashboard_link(worker.id) do
        {:ok, url} -> json(conn, %{url: url})
        {:error, :no_account} -> conn |> put_status(:not_found) |> json(%{error: "no_payout_account", message: "Set up payouts first."})
        {:error, _reason} -> unavailable(conn)
      end
    end)
  end

  @doc """
  GET /api/v1/stripe/connect/refresh?t=: Stripe sends the worker here when their onboarding
  link expired. The signed token (1 hour) says which worker: never a Stripe account id.
  """
  def connect_refresh(conn, %{"t" => token}) do
    with {:ok, worker_id} <- Phoenix.Token.verify(UdoWeb.Endpoint, @link_salt, token, max_age: @link_max_age_s),
         {:ok, url} <- Payouts.onboarding_link(worker_id, connect_url("refresh", token), connect_url("return", token)) do
      redirect(conn, external: url)
    else
      _ -> link_expired(conn)
    end
  end

  def connect_refresh(conn, _params), do: link_expired(conn)

  @doc """
  GET /api/v1/stripe/connect/return: back to the pros app. Marks nothing as done: the app
  asks GET /worker/earnings, which asks Stripe.
  """
  def connect_return(conn, _params), do: redirect(conn, external: "birdypro://payouts-done")

  defp link_expired(conn) do
    conn
    |> put_status(:gone)
    |> put_resp_content_type("text/plain")
    |> send_resp(410, "This link expired. Open the app and tap Set up payouts again.")
  end

  defp connect_url(kind, token), do: UdoWeb.Endpoint.url() <> "/api/v1/stripe/connect/#{kind}?" <> URI.encode_query(t: token)

  defp with_provider(conn, fun) do
    worker = conn.assigns.current_user

    if Udo.Messages.provider?(worker),
      do: fun.(worker),
      else: conn |> put_status(:forbidden) |> json(%{error: "providers_only"})
  end

  defp unavailable(conn) do
    conn
    |> put_status(:service_unavailable)
    |> json(%{error: "Payments are unavailable right now. Please try again shortly."})
  end
end
