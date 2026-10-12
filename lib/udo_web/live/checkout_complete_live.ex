defmodule UdoWeb.CheckoutCompleteLive do
  @moduledoc """
  /checkout/complete?payment_intent=… — where Stripe sends the browser back if
  a bank redirect happened during card confirmation (rare: holds are cards only,
  so 3-D Secure normally stays in a modal).

  The checkout page is gone by then, so this rebuilds the order from the cart
  and the fees kept on the hold, and places it through the same idempotent path
  (`Udo.Payments.Checkout.place_order/3`): reloading the page can't place twice,
  and a refused order releases the hold.
  """
  use UdoWeb, :live_view

  alias Udo.Payments
  alias Udo.Payments.Checkout
  alias UdoWeb.CheckoutAttrs

  @impl true
  def mount(params, _session, socket) do
    socket = assign(socket, result: :working, store_name: nil, brand_id: nil)

    if connected?(socket),
      do: {:ok, finish(socket, socket.assigns[:current_user], params["payment_intent"]), layout: {UdoWeb.Layouts, :app}},
      else: {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end

  defp finish(socket, nil, _intent_id), do: assign(socket, result: {:error, "Please sign in to finish your order."})

  defp finish(socket, user, intent_id) when is_binary(intent_id) do
    # Already placed (a reload, or the checkout page got there first): the ordered
    # lines are gone from the cart, so don't rebuild from it.
    case Payments.order_for_intent(intent_id) do
      %Udo.Orders.Order{user_id: user_id} = order when user_id == user.id ->
        assign(socket, result: :placed, store_name: order.brand_name)

      %Udo.Orders.Order{} ->
        assign(socket, result: {:error, "We couldn't find this payment. Your card wasn't charged."})

      nil ->
        place_from_cart(socket, user, intent_id)
    end
  end

  defp finish(socket, _user, _intent_id), do: assign(socket, result: {:error, "This link is missing its payment."})

  defp place_from_cart(socket, user, intent_id) do
    user_id = to_string(user.id)

    with {:ok, %{metadata: %{"user_id" => ^user_id} = meta}} <- Payments.adapter().retrieve_intent(intent_id),
         cart when not is_nil(cart) <- Udo.Carts.get_cart(user.id, meta["brand_id"]) do
      fees = CheckoutAttrs.fees_from_metadata(meta)
      attrs = CheckoutAttrs.build(cart, meta["brand_id"], cart.brand_name, fees)

      case Checkout.place_order(user, attrs, intent_id) do
        {:ok, _order} -> assign(socket, result: :placed, store_name: cart.brand_name)
        {:error, reason} when reason == :cart_changed or elem(reason, 0) == :items_unavailable ->
          assign(socket, result: {:cart_error, UdoWeb.Api.PaymentErrors.message(reason)}, brand_id: meta["brand_id"])

        # No tax from Stripe: no order, and the hold was released.
        {:error, :hold_without_tax} ->
          assign(socket, result: {:error, UdoWeb.Api.PaymentErrors.message(:hold_without_tax)})

        {:error, _reason} -> assign(socket, result: {:error, "We couldn't place this order, and your card wasn't charged."})
      end
    else
      _ -> assign(socket, result: {:error, "We couldn't find this payment. Your card wasn't charged."})
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex min-h-[50vh] max-w-md flex-col items-center justify-center px-4 text-center">
      <%= case @result do %>
        <% :working -> %>
          <p class="text-sm text-gray-600">Finishing your order…</p>
        <% :placed -> %>
          <div class="mb-4 text-6xl">🎉</div>
          <h1 class="text-2xl font-bold text-black">Order placed successfully!</h1>
          <p class="mt-2 text-sm text-gray-600">Your order from {@store_name} has been received.</p>
          <.link navigate={~p"/orders"} class="mt-6 inline-flex rounded-xl bg-orange-500 px-6 py-3 text-sm font-bold text-white">
            View Your Orders
          </.link>
        <% {:cart_error, message} -> %>
          <h1 class="text-xl font-bold text-black">Your cart changed</h1>
          <p class="mt-2 text-sm text-gray-600">{message}</p>
          <.link navigate={~p"/checkout?brand_id=#{@brand_id}"} class="mt-6 inline-flex rounded-xl bg-orange-500 px-6 py-3 text-sm font-bold text-white">
            Review your cart
          </.link>
        <% {:error, message} -> %>
          <h1 class="text-xl font-bold text-black">{message}</h1>
          <.link navigate={~p"/checkout"} class="mt-6 inline-flex rounded-xl bg-orange-500 px-6 py-3 text-sm font-bold text-white">
            Back to checkout
          </.link>
      <% end %>
    </div>
    """
  end
end
