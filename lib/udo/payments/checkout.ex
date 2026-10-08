defmodule Udo.Payments.Checkout do
  @moduledoc """
  Paying for an order, the same for the iOS app and the web:

    1. `start/2`: the server prices the order (`price/1`) and holds
       `hold_cents(total)` on a new payment intent. The client confirms the
       card with Stripe (PaymentSheet / Payment Element).
    2. `place_order/3`: the order is created only when that intent is held
       (`requires_capture`), belongs to the caller, and holds exactly
       `hold_cents` of the same server price. One order per intent: repeating
       the call returns the same order. If the order is refused (zone check,
       validation, mismatch) the hold is released right away.

  `attrs` are order attrs with string keys and `items_snapshot` lines
  (`Udo.Picking.Items.new_line/2`), as built for `Udo.Orders.create_order/3`.
  """

  require Logger

  alias Udo.{Money, Orders, Payments, Repo}
  alias Udo.Orders.Order
  alias Udo.Picking.Totals

  # Placeholder fees until delivery is priced by distance (what web checkout charged so far).
  @delivery_fee "5.00"
  @service_fee "1.50"

  @doc """
  The one place fees come from: cart drawer, checkout page, cart API, order and hold.

  Options: `item_count` (no items, no fees), `mode` ("delivery" or "pickup"; pickup
  has no delivery fee) and `address`, ignored for now: the delivery fee will come
  from the distance to it.
  """
  def fees(subtotal, opts \\ []) do
    has_items = Keyword.get(opts, :item_count, 0) > 0
    pickup = to_string(Keyword.get(opts, :mode, "delivery")) == "pickup"
    _address = Keyword.get(opts, :address)

    %{
      delivery_fee: Money.new(if(has_items and not pickup, do: @delivery_fee, else: 0)),
      service_fee: Money.new(if(has_items, do: @service_fee, else: 0)),
      tax: Totals.tax(subtotal)
    }
  end

  @doc """
  Server price: subtotal from the lines, tax recomputed, tip as sent. Fees come from
  `fees/2` when the request opts in (`"server_pricing"`: the web, and app builds that
  show the server's total); older app builds keep the fees they sent and showed.
  """
  def price(attrs) do
    lines = attrs["items_snapshot"] || []
    subtotal = lines |> Enum.map(& &1["line_total"]) |> Money.sum()
    tax = Totals.tax(subtotal)

    {delivery_fee, service_fee} =
      if attrs["server_pricing"] in [true, "true"] do
        f = fees(subtotal, item_count: lines |> Enum.map(&(&1["qty"] || 0)) |> Enum.sum(), mode: attrs["delivery_mode"])
        {f.delivery_fee, f.service_fee}
      else
        {Money.new(attrs["delivery_fee"]), Money.new(attrs["service_fee"])}
      end

    total = Money.sum([subtotal, tax, delivery_fee, service_fee, attrs["tip"]])
    %{subtotal: subtotal, tax: tax, delivery_fee: delivery_fee, service_fee: service_fee, total: total}
  end

  @doc "Order attrs with the server's money in place of what the client sent."
  def priced(attrs) do
    q = price(attrs)

    Map.merge(attrs, %{
      "subtotal" => q.subtotal,
      "tax" => q.tax,
      "total_amount" => q.total,
      "delivery_fee" => q.delivery_fee,
      "service_fee" => q.service_fee,
      "tip" => Money.new(attrs["tip"])
    })
  end

  @doc """
  Holds the card for this checkout. Returns what the client needs to confirm it.
  `extra_metadata` is stored on the hold (the web keeps its fees there for the
  bank-redirect return page).

  `opts[:idempotency_key]` (the apps' optional `Idempotency-Key` header) makes a
  retried request return the same hold instead of a second one. Clients derive it
  from the order contents, so a changed cart, tip or address gets a new key.
  """
  def start(user, attrs, extra_metadata \\ %{}, opts \\ []) do
    %{total: total} = price(attrs)
    hold = Payments.hold_cents(total)
    metadata = Map.merge(extra_metadata, Payments.metadata(user.id, attrs["brand_id"], attrs["cart_id"]))

    with {:ok, intent} <- create_intent(user, hold, metadata, opts[:idempotency_key]) do
      {:ok,
       %{
         payment_intent_id: intent.id,
         client_secret: intent.client_secret,
         total: Money.to_string(total),
         hold_amount: Payments.cents_to_money(hold),
         hold_cents: hold,
         publishable_key: Payments.publishable_key()
       }}
    end
  end

  # Stripe keys are account-wide: scoping them to the user means one customer's key
  # can never return another customer's intent. Anything that doesn't look like a
  # client-made key is ignored rather than trusted.
  defp create_intent(user, hold, metadata, key) when is_binary(key) do
    if key =~ ~r/^[A-Za-z0-9_-]{8,100}$/ do
      case Payments.adapter().create_intent(hold, metadata, idempotency_key: "intent:#{user.id}:#{key}") do
        # Same key, different params (a client bug, or a retry past Stripe's 24h):
        # never let that block a payment.
        {:error, :idempotency_conflict} ->
          Logger.warning("[payments] idempotency key reused with different params; holding without it")
          Payments.adapter().create_intent(hold, metadata, [])

        result ->
          result
      end
    else
      create_intent(user, hold, metadata, nil)
    end
  end

  defp create_intent(_user, hold, metadata, _key), do: Payments.adapter().create_intent(hold, metadata, [])

  @doc """
  Places the order for a held intent. `{:ok, order}` (new, or the one already
  placed with this intent), or `{:error, reason}` with the hold released.
  """
  def place_order(user, attrs, intent_id) when is_binary(intent_id) and intent_id != "" do
    attrs = priced(attrs)

    case Payments.order_for_intent(intent_id) do
      %Order{user_id: user_id} = order when user_id == user.id ->
        {:ok, order}

      %Order{} ->
        {:error, :payment_user_mismatch}

      nil ->
        hold = Payments.hold_cents(attrs["total_amount"])

        attrs =
          Map.merge(attrs, %{
            "payment_intent_id" => intent_id,
            "authorized_cents" => hold,
            "payment_status" => "authorized"
          })

        user
        |> Orders.create_order(attrs,
          authorize_payment: fn _user, _attrs -> verify(user, intent_id, hold) end,
          clear_cart: cart_to_clear(attrs)
        )
        |> after_create(user, intent_id)
    end
  end

  def place_order(_user, _attrs, _intent_id), do: {:error, :payment_required}

  # Web checkouts come from a saved cart (`UdoWeb.CheckoutAttrs`): the lines they
  # ordered leave it with the order. Mobile carts are on the device, so no cart_item_ids.
  defp cart_to_clear(%{"cart_id" => cart_id, "cart_item_ids" => [_ | _] = ids}) do
    case Ecto.UUID.cast(cart_id) do
      {:ok, cart_id} -> {cart_id, for(id <- ids, {:ok, id} <- [Ecto.UUID.cast(id)], do: id)}
      :error -> nil
    end
  end

  defp cart_to_clear(_attrs), do: nil

  defp verify(user, intent_id, hold) do
    user_id = to_string(user.id)

    case Payments.adapter().retrieve_intent(intent_id) do
      {:ok, %{metadata: %{"user_id" => other}}} when other != user_id -> {:error, :payment_user_mismatch}
      {:ok, %{status: "requires_capture", amount: ^hold}} -> :ok
      {:ok, %{status: "requires_capture", amount: amount}} -> {:error, {:payment_amount_mismatch, amount, hold}}
      {:ok, %{status: status}} -> {:error, {:payment_not_authorized, status}}
      {:error, reason} -> {:error, {:payment_unavailable, reason}}
    end
  end

  defp after_create({:ok, order}, _user, _intent_id), do: {:ok, order}

  defp after_create({:error, %Ecto.Changeset{} = changeset} = error, user, intent_id) do
    # Two requests raced with the same intent: the other one placed it.
    if Keyword.has_key?(changeset.errors, :payment_intent_id) do
      case Repo.get_by(Order, payment_intent_id: intent_id, user_id: user.id) do
        %Order{} = order -> {:ok, order}
        nil -> refuse(error, user, intent_id)
      end
    else
      refuse(error, user, intent_id)
    end
  end

  defp after_create(error, user, intent_id), do: refuse(error, user, intent_id)

  # No order means no hold: release the customer's card now, not in 7 days.
  defp refuse({:error, reason} = error, user, intent_id) do
    unless match?(:payment_user_mismatch, reason) do
      case Payments.release_orphan(intent_id, to_string(user.id)) do
        {:ok, _} -> Logger.info("[payments] released hold #{intent_id}: order refused (#{inspect(reason)})")
        _ -> :ok
      end
    end

    error
  end
end
