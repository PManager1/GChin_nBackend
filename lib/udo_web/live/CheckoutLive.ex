
defmodule UdoWeb.CheckoutLive do
  @moduledoc """
  Standalone checkout page mockup.
  """
  use UdoWeb, :live_view

  require Logger

  alias Udo.Payments.Checkout
  alias UdoWeb.CheckoutAttrs



  defp load_cart(socket, brand_id) do
    user = socket.assigns[:current_user]
    cart = brand_id && user && Udo.Carts.get_cart(user.id, brand_id)
    summary = Udo.Carts.calculate_summary(cart)

    subtotal = Decimal.to_float(summary.subtotal)

    # keep whatever tip option the user already picked
    tip =
      case socket.assigns[:tip_pct] || 15 do
        "custom" -> socket.assigns.custom_tip_amount
        pct -> Float.round(subtotal * (pct / 100), 2)
      end

    socket
    |> assign(
      cart: cart,
      summary: summary,
      brand_id: brand_id,
      store_name: (cart && cart.brand_name) || "Store",
      subtotal: subtotal,
      tip: tip,
      item_count: summary.item_count,
      cart_count: summary.item_count,
      # Lines the store no longer sells: checkout waits until they're removed.
      unavailable_items: unavailable_items(cart),
      # Food stores: the customer is told the cancel rule before paying (Udo.Picking.can_cancel?/1).
      food_store?: food_store?(socket.assigns[:brand_id], brand_id, socket.assigns[:food_store?])
    )
    |> with_fees()
  end

  # Looked up once per store, not on every cart change.
  defp food_store?(same, same, known) when is_boolean(known), do: known

  defp food_store?(_old, brand_id, _known) when is_binary(brand_id) and brand_id != "" do
    case Udo.Repo.get(Udo.Brands.Brand, brand_id) do
      %{brand_type: type} -> Udo.Brands.food_store?(type)
      nil -> false
    end
  end

  defp food_store?(_old, _brand_id, _known), do: false

  defp unavailable_items(nil), do: []

  defp unavailable_items(cart) do
    ids = Udo.Carts.unavailable_ids(cart)
    Enum.filter(cart.items, &MapSet.member?(ids, &1.id))
  end

  # Fees from the server's rule (Checkout.fees/2) for the chosen mode; the order and the
  # card hold are priced by the same function. Tax only ever comes from Stripe (quote_tax/1):
  # until it answers, the tax and the total show "Calculating…", never a guessed number.
  defp with_fees(socket) do
    a = socket.assigns
    fees =
      Checkout.fees(a.summary.subtotal,
        item_count: a.item_count,
        mode: a[:delivery_mode] || "delivery",
        brand_id: a.brand_id,
        miles: a[:delivery_miles]
      )
    delivery_fee = Decimal.to_float(fees.delivery_fee)
    service_fee = Decimal.to_float(fees.service_fee)

    socket
    |> assign(delivery_fee: delivery_fee, service_fee: service_fee, taxes: nil, total: nil, tax_cents: nil, tax_quote: nil)
    |> quote_tax()
  end

  # Tax and total: a number only once Stripe answered.
  defp money_or_status(amount, :ready) when is_number(amount), do: "$" <> :erlang.float_to_binary(amount * 1.0, decimals: 2)
  defp money_or_status(_amount, :error), do: "Not available"
  defp money_or_status(_amount, _loading), do: "Calculating…"

  # The server's own price for this checkout, with Stripe's tax (Checkout.quote/3, the same steps
  # as the hold, which then reuses this calculation). Only once connected, and only with a cart.
  # A newer quote always wins over an older one still on its way (start_async).
  defp quote_tax(socket) do
    a = socket.assigns

    if connected?(socket) and a[:current_user] && a[:cart] && a.cart.items != [] do
      user = a.current_user
      attrs = order_attrs(socket)
      miles = a[:delivery_miles]

      socket
      |> assign(tax_status: :loading)
      |> start_async(:tax, fn -> Checkout.quote(user, attrs, miles: miles) end)
    else
      assign(socket, tax_status: :loading)
    end
  end

  @impl true
  def handle_async(:tax, {:ok, {:ok, q}}, socket) do
    # A tax error shown earlier is answered now.
    error = if socket.assigns.tax_status == :error, do: nil, else: socket.assigns.payment_error
    {:noreply, socket |> show_quote(q) |> assign(payment_error: error)}
  end

  # No Stripe answer: no number at all, and checkout can't start.
  def handle_async(:tax, {:ok, {:error, reason}}, socket) do
    # Only the reason's name: the full reason can carry the address.
    Logger.info("[checkout] no tax quote: #{inspect(if is_tuple(reason), do: elem(reason, 0), else: reason)}")
    {:noreply, assign(socket, taxes: nil, total: nil, tax_cents: nil, tax_status: :error, payment_error: start_error_message(reason))}
  end

  # A newer quote replaced this one (the customer changed something): the newer one answers.
  def handle_async(:tax, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  # Only that it crashed: the reason can carry the order's address.
  def handle_async(:tax, {:exit, _reason}, socket) do
    Logger.warning("[checkout] tax quote crashed")
    {:noreply, assign(socket, taxes: nil, total: nil, tax_status: :error, payment_error: start_error_message(:tax_unavailable))}
  end

  # Stripe's tax and the total, with the quote the hold sends back (the tax gate checks it).
  defp show_quote(socket, q) do
    a = socket.assigns
    taxes = Decimal.to_float(q.tax)

    assign(socket, taxes: taxes, tax_status: :ready, tax_cents: q.tax_result.tax_cents, tax_quote: q[:tax_quote],
      total: Float.round(a.subtotal + a.delivery_fee + a.service_fee + taxes + a.tip, 2))
  end




  # @impl true
  # def mount(params, _session, socket) do
  #   user = socket.assigns[:current_user]
  #   active_carts = (user && Udo.Carts.list_active_carts(user.id)) || []

  #   brand_id = params["brand_id"] || (List.first(active_carts) && List.first(active_carts).brand_id)
  #   cart = brand_id && user && Udo.Carts.get_cart(user.id, brand_id)
  #   summary = Udo.Carts.calculate_summary(cart)

  #   subtotal = Decimal.to_float(summary.subtotal)
  #   delivery_fee = Decimal.to_float(summary.delivery_fee)
  #   tip = Float.round(subtotal * 0.15, 2)
  #   total = Float.round(subtotal + delivery_fee + @service_fee + taxes + tip, 2)

  #   socket =
  #     assign(socket,
  #       cart: cart,
  #       summary: summary,
  #       brand_id: brand_id,
  #       store_name: (cart && cart.brand_name) || "Store",
  #       address: "123 Main St, Washington, DC 20001",
  #       delivery_mode: "delivery",
  #       speed: "standard",
  #       tip_pct: 15,
  #       custom_tip_amount: 5.0,
  #       promo_open: false,
  #       promo_code: "",
  #       promo_applied: false,
  #       share_consent: true,
  #       placed: false,
  #       subtotal: subtotal,
  #       delivery_fee: delivery_fee,
  #       service_fee: @service_fee,
  #       tip: tip,
  #       total: total,
  #       item_count: summary.item_count,
  #       show_payment_modal: false,
  #       selected_payment_method: "VISA •••• 4242"
  #     )

  #     |> load_cart(brand_id)

  #   {:ok, assign(socket, cart_count: summary.item_count, current_address: nil), layout: {UdoWeb.Layouts, :app}}
  # end

  # How long "Continue with that account" stays usable after the phone check.
  @switch_window_s 10 * 60

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns[:current_user]
    active_carts = (user && Udo.Carts.list_active_carts(user.id)) || []
    brand_id = params["brand_id"] || (List.first(active_carts) && List.first(active_carts).brand_id)

    default_address = user && Udo.Addresses.get_default_address(user.id)
    display_address = default_address && default_address.display

    socket =
      socket
      |> assign(
        # address: "123 Main St, Washington, DC 20001",
        delivery_mode: "delivery",
        speed: "standard",
        tip_pct: tip_from_params(params["tip"]),
        custom_tip_amount: custom_tip_from_params(params["tip_amount"]),
        promo_open: false,
        promo_code: "",
        promo_applied: false,
        share_consent: true,
        placed: false,
        show_payment_modal: false,
        selected_payment_method: "VISA •••• 4242",
        # Card hold for this checkout (Udo.Payments.Checkout); nil until "Continue to payment".
        payment: nil,
        paying: false,
        payment_error: nil,
        # current_address: nil,
        address: display_address,
        current_address: display_address,
        # Phone step (login → phone → payment). :done once the account has a verified phone.
        phone_stage: if(user && user.phone, do: :done, else: :enter),
        phone_input: nil,
        phone_message: nil,
        merge_token: nil,
        # "Continue with that account": the id stays here on the server (never from the
        # browser) and expires; the login token is only made when they tap.
        other_account: nil,
        # Switching to the account that owns the phone: a one-time login posted to /session.
        switch_token: nil,
        link_pending: nil
      )
      |> put_address(default_address, brand_id)
      |> load_cart(brand_id)
      |> check_address_zone()

    {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end

  # Tip picked in the cart sidebar (?tip=20); anything else falls back to 15%.
  defp tip_from_params(tip) when tip in ["15", "20", "30"], do: String.to_integer(tip)
  defp tip_from_params("custom"), do: "custom"
  defp tip_from_params(_), do: 15

  # Amount typed in the cart sidebar (?tip=custom&tip_amount=7.50); $5.00 if missing or bad.
  defp custom_tip_from_params(amount) do
    case amount && Float.parse(amount) do
      {f, ""} when f >= 0 -> Float.round(f, 2)
      _ -> 5.0
    end
  end

  # Zone check for the default address. assign_async only runs on the connected
  # mount, so the (possible) geocode call doesn't run twice or block first paint.
  # submit_order re-checks on the server either way.
  defp check_address_zone(socket) do
    user = socket.assigns[:current_user]

    assign_async(socket, :address_zone, fn ->
      result =
        case user && Udo.Addresses.get_default_address(user.id) do
          nil ->
            :no_address

          address ->
            case Udo.Addresses.check_saved_address(address) do
              {:ok, _address} -> :ok
              {:error, reason} -> reason
            end
        end

      {:ok, %{address_zone: result}}
    end)
  end

  defp zone_notice(:paused), do: Udo.ServiceArea.Copy.paused_message()
  defp zone_notice({:out_of_zone, place}), do: Udo.ServiceArea.Copy.out_of_zone_message(place[:city]) <> ". Pick an address in our delivery area."
  defp zone_notice(:geocode_failed), do: "We couldn't verify this address. Try picking it again."
  defp zone_notice(_), do: nil

  defp order_error_message({:out_of_zone, place}),
    do: Udo.ServiceArea.Copy.out_of_zone_message(place[:city]) <> " — pick another address to order."

  defp order_error_message(:paused), do: Udo.ServiceArea.Copy.paused_message()
  defp order_error_message(:geocode_failed), do: Udo.ServiceArea.Copy.geocode_failed_message()
  defp order_error_message({:payment_amount_mismatch, _, _}),
    do: "Your order changed while you were paying. Your card wasn't charged; please pay again."

  defp order_error_message({:payment_not_authorized, _}), do: "Your card wasn't authorized. Try again or use another card."
  defp order_error_message(reason)
       when reason in [:cart_changed, :no_address, :bad_address, :nothing_to_tax, :tax_unavailable, :hold_without_tax] or
              elem(reason, 0) == :items_unavailable,
       do: UdoWeb.Api.PaymentErrors.message(reason)
  defp order_error_message(_), do: "Could not place order. Your card wasn't charged; please try again."

  defp cart_error?(reason), do: reason in [:cart_changed, :cart_not_found] or match?({:items_unavailable, _}, reason)

  defp start_error_message(:paused), do: Udo.ServiceArea.Copy.paused_message()
  defp start_error_message(:phone_required), do: "Add your phone number first so your shopper can reach you."

  defp start_error_message(reason) do
    if cart_error?(reason) or reason in [:no_address, :bad_address, :tax_unavailable, :nothing_to_tax, :too_many_tax_checks, :update_app],
      do: UdoWeb.Api.PaymentErrors.message(reason),
      else: "Payments are unavailable right now. Please try again shortly."
  end

  defp phone_error(:rate_limited), do: "Too many codes. Please try again in an hour."
  defp phone_error(:unsupported_phone), do: "Please use a US phone number."
  defp phone_error(_), do: "Couldn't send the code. Check the number and try again."


  @impl true
    def handle_event("open_payment_modal", _params, socket) do
      {:noreply, assign(socket, show_payment_modal: true)}
    end

  @impl true
  def handle_event("go_back", _, socket) do
    {:noreply, socket}
  end

  # One tap removes every line the store no longer sells.
  def handle_event("remove_unavailable", _, socket) do
    %{current_user: user, brand_id: brand_id, unavailable_items: items} = socket.assigns
    for item <- items, do: Udo.Carts.set_quantity(user.id, brand_id, item.product_key, 0)
    {:noreply, socket |> load_cart(brand_id) |> reset_payment()}
  end

  def handle_event("toggle_delivery_mode", _, socket) do
    new_mode = if socket.assigns.delivery_mode == "delivery", do: "pickup", else: "delivery"

    {:noreply, socket |> assign(delivery_mode: new_mode) |> with_fees() |> reset_payment()}
  end

  def handle_event("select_speed", %{"speed" => speed}, socket) do
    {:noreply, assign(socket, :speed, speed)}
  end

  def handle_event("update_tip", %{"tip" => tip_val}, socket) do
    tip_pct = case tip_val do
      "custom" -> "custom"
      "0" -> 0
      val -> String.to_integer(val)
    end

    tip = case tip_pct do
      "custom" -> socket.assigns.custom_tip_amount
      0 -> 0.0
      pct -> Float.round(socket.assigns.subtotal * (pct / 100), 2)
    end

    {:noreply, socket |> assign(tip_pct: tip_pct, tip: tip) |> with_fees() |> reset_payment()}
  end

  def handle_event("custom_tip_change", %{"custom_tip_amount" => val}, socket) do
    parsed = case Float.parse(val) do
      {f, _} -> f
      :error -> 5.0
    end

    {:noreply, socket |> assign(custom_tip_amount: parsed, tip: parsed) |> with_fees() |> reset_payment()}
  end

  def handle_event("toggle_promo", _, socket) do
    {:noreply, assign(socket, :promo_open, not socket.assigns.promo_open)}
  end

  def handle_event("promo_change", %{"promo_code" => code}, socket) do
    {:noreply, assign(socket, :promo_code, code)}
  end

  def handle_event("apply_promo", _, socket) do
    {:noreply, assign(socket, promo_applied: true, promo_open: false, promo_code: "")}
  end

  def handle_event("toggle_consent", _, socket) do
    {:noreply, assign(socket, :share_consent, not socket.assigns.share_consent)}
  end

  # ---- Login + phone step (before any payment) ----

  def handle_event("open_signin", _, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_signin_modal: true)
    {:noreply, socket}
  end

  def handle_event("phone_send", %{"phone" => phone}, socket) do
    case Udo.Auth.send_phone_code(socket.assigns.current_user, phone) do
      {:ok, e164} ->
        {:noreply, assign(socket, phone_stage: :code, phone_input: e164, phone_message: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, phone_message: phone_error(reason))}
    end
  end

  def handle_event("phone_verify", %{"code" => code}, socket) do
    %{current_user: user, phone_input: phone} = socket.assigns

    case Udo.Auth.verify_phone_code(user, phone, String.trim(code), :checkout) do
      {:ok, :saved, user} ->
        {:noreply, assign(socket, current_user: Udo.Repo.preload(user, :profile), phone_stage: :done, phone_message: nil)}

      {:ok, :belongs_to_other, token} ->
        {:noreply, assign(socket, phone_stage: :other_account, merge_token: token, phone_message: nil)}

      {:error, :too_many_attempts} ->
        {:noreply, assign(socket, phone_message: "Too many wrong codes. Please try again in an hour.")}

      {:error, _} ->
        {:noreply, assign(socket, phone_message: "That code didn't match. Try again.")}
    end
  end

  def handle_event("phone_back", _, socket), do: {:noreply, assign(socket, phone_stage: :enter, phone_message: nil)}

  # "We'll use that one": move into the account that owns the phone, then reload checkout as it.
  def handle_event("use_other_account", _, socket) do
    case Udo.Auth.merge_accounts(socket.assigns.current_user, socket.assigns.merge_token, new_session: false) do
      {:ok, :merged, account, _} ->
        {:noreply, assign(socket, switch_token: Udo.Auth.web_login_token(account))}

      {:ok, :kept_both, account, _} ->
        until = DateTime.add(DateTime.utc_now(), @switch_window_s, :second)
        {:noreply, assign(socket, phone_stage: :kept_both, merge_token: nil, other_account: %{id: account.id, until: until})}

      {:error, _} ->
        {:noreply, assign(socket, phone_stage: :enter, phone_message: "That took too long. Please enter your phone again.")}
    end
  end

  # Ignores anything the browser sends: only the account id held on the server counts.
  def handle_event("switch_account", _params, socket) do
    with %{id: id, until: until} <- socket.assigns.other_account,
         true <- DateTime.compare(DateTime.utc_now(), until) == :lt,
         %Udo.Accounts.User{} = account <- Udo.Repo.get(Udo.Accounts.User, id) do
      {:noreply, assign(socket, other_account: nil, switch_token: Udo.Auth.web_login_token(account))}
    else
      _ ->
        {:noreply,
         assign(socket,
           other_account: nil,
           phone_stage: :enter,
           phone_message: "That took too long. Please verify your phone again."
         )}
    end
  end

  # Step 1: price the order on the server and hold the card for total + buffer.
  def handle_event("start_payment", _, socket) do
    user = socket.assigns.current_user
    attrs = order_attrs(socket)

    # The miles this page priced with go to the hold, so it holds exactly what was shown.
    case Checkout.start(user, attrs, CheckoutAttrs.fees_metadata(fees(socket)), miles: socket.assigns.delivery_miles) do
      {:ok, hold} ->
        {:noreply, assign(socket, payment: hold, payment_error: nil)}

      # Stripe's tax changed since the page showed it (an older cached quote): the customer
      # sees the new tax and total and stays here. Pay works again with the new numbers.
      {:error, {:price_changed, q}} ->
        {:noreply, socket |> show_quote(q) |> assign(payment_error: "Tax was updated. Please check the total.")}

      {:error, reason} ->
        Logger.warning("[checkout] couldn't start payment: #{inspect(reason)}")
        # A cart error means the page is out of date: show the cart as it is now.
        socket = if cart_error?(reason), do: load_cart(socket, socket.assigns.brand_id), else: socket
        {:noreply, assign(socket, payment_error: start_error_message(reason))}
    end
  end

  # Step 2: the StripePayment hook confirms the card in Stripe's own frame (3-D Secure in a modal).
  def handle_event("pay", _, %{assigns: %{payment: %{}}} = socket) do
    {:noreply, socket |> assign(paying: true, payment_error: nil) |> push_event("stripe:confirm", %{})}
  end

  def handle_event("pay", _, socket), do: {:noreply, socket}

  def handle_event("payment_failed", %{"message" => message}, socket) do
    {:noreply, assign(socket, paying: false, payment_error: message)}
  end

  # Step 3: the card is held; place the order (refused orders release the hold).
  def handle_event("payment_confirmed", %{"payment_intent_id" => intent_id}, socket) do
    case Checkout.place_order(socket.assigns.current_user, order_attrs(socket), intent_id) do
      {:ok, _order} ->
        # The ordered lines left the cart with the order; show what's left (usually nothing).
        link = Udo.Auth.link_pending(socket.assigns.current_user.id)
        {:noreply, socket |> load_cart(socket.assigns.brand_id) |> assign(placed: true, paying: false, link_pending: link)}

      {:error, reason} ->
        socket = if cart_error?(reason), do: load_cart(socket, socket.assigns.brand_id), else: socket

        {:noreply,
         socket
         |> reset_payment()
         |> assign(payment_error: order_error_message(reason))}
    end
  end

  def handle_event("change_address", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_address_modal: true)
    {:noreply, socket}
  end

  def handle_event("open_delivery_speed_modal", _params, socket) do
    # Target HeaderComponent (the single source of truth for the modal state)
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_schedule_modal: true)
    {:noreply, socket}
  end

  defp order_attrs(socket) do
    CheckoutAttrs.build(socket.assigns.cart, socket.assigns.brand_id, socket.assigns.store_name, fees(socket))
  end

  defp fees(socket) do
    %{delivery_fee: socket.assigns.delivery_fee, service_fee: socket.assigns.service_fee, tip: socket.assigns.tip,
      address: socket.assigns.address, address_id: socket.assigns.address_id, mode: socket.assigns.delivery_mode,
      shown_tax_cents: socket.assigns[:tax_cents], tax_quote: socket.assigns[:tax_quote]}
  end

  # The address this checkout delivers to: its id goes on the order (so the server
  # prices the same spot) and its road miles from the store price grocery delivery
  # (one Google call per address, reused by the hold). Only once connected: the first,
  # static render would be a second call for the same page load.
  defp put_address(socket, address, brand_id) do
    delivery = address && %{"latitude" => address.latitude, "longitude" => address.longitude}
    miles = if connected?(socket), do: Checkout.delivery_miles(brand_id, delivery)
    assign(socket, address_id: address && address.id, delivery_miles: miles)
  end

  # A started payment was sized for the old total; any price change starts over.
  defp reset_payment(socket), do: assign(socket, payment: nil, paying: false)

  # Prefills Stripe's Link email/phone from the account so it isn't asked for every order.
  # Anything we can't trust is left out rather than guessed. Same rule as the iOS checkout.
  defp stripe_prefill(%{email: email, phone: phone}), do: %{email: stripe_email(email), phone: stripe_phone(phone)}
  defp stripe_prefill(_), do: %{email: nil, phone: nil}

  defp stripe_email(email) when is_binary(email) do
    email = String.trim(email)
    # Apple relay addresses aren't useful to Stripe Link: leave them out.
    if String.contains?(email, "@") and not String.ends_with?(email, "@privaterelay.appleid.com"), do: email
  end

  defp stripe_email(_), do: nil

  # E.164 only: "+…" as stored, or a US number with/without its leading 1.
  defp stripe_phone(phone) when is_binary(phone) do
    cleaned = String.replace(phone, ~r/[\s\-().]/, "")

    cond do
      cleaned =~ ~r/\A\+\d{8,15}\z/ -> cleaned
      cleaned =~ ~r/\A\d{10}\z/ -> "+1" <> cleaned
      cleaned =~ ~r/\A1\d{10}\z/ -> "+" <> cleaned
      true -> nil
    end
  end

  defp stripe_phone(_), do: nil

   @impl true
   # A different address can mean a different delivery fee (grocery is priced by
   # the mile): reprice now, and drop a hold made for the old price.
   def handle_info({:address_selected, %{display: display} = picked}, socket) do
     user = socket.assigns.current_user
     address = (picked[:id] && Udo.Addresses.get_user_address(user.id, picked[:id])) || Udo.Addresses.get_default_address(user.id)

     {:noreply,
      socket
      |> assign(address: display, current_address: display)
      |> put_address(address, socket.assigns.brand_id)
      |> with_fees()
      |> reset_payment()
      |> check_address_zone()}
   end

      # Handles clicking the close button or backdrop in PaymentModal
  @impl true
  def handle_info(:close_payment_modal, socket) do
      {:noreply, assign(socket, show_payment_modal: false)}
    end

  # Handles selecting a payment method in PaymentModal
  @impl true
  def handle_info({:payment_method_selected, label}, socket) do
      {:noreply,
      socket
      |> assign(
        selected_payment_method: label,
        show_payment_modal: false
      )}
    end

  @impl true
  def handle_info({:cart_updated, brand_id}, socket) do
    {:noreply, socket |> load_cart(brand_id) |> reset_payment()}
  end





  @impl true
  def render(assigns) do
    ~H"""
      <div class="mx-auto max-w-[1085px]">
        <%= if @placed do %>
          <div class="mx-auto flex min-h-[50vh] max-w-md flex-col items-center justify-center text-center">
            <div class="mb-4 text-6xl">🎉</div>
            <h1 class="text-2xl font-bold text-black">Order placed successfully!</h1>
            <p class="mt-2 text-sm text-gray-600">Your order from {@store_name} has been received.</p>

            <.link
              navigate={~p"/orders"}
              class="mt-6 inline-flex items-center justify-center rounded-xl bg-orange-500 px-6 py-3 text-sm font-bold text-white shadow-md hover:bg-orange-600 transition"
            >
              View Your Orders
            </.link>

            <%!-- After a checkout merge: connect the login they used, now that the order is in. --%>
            <div :if={@link_pending} class="mt-8 w-full rounded-2xl border border-gray-200 bg-white p-5 text-left">
              <p class="text-sm font-semibold text-gray-900">Connect {String.capitalize(@link_pending)} so it opens this account next time.</p>
              <a
                href={"/auth/oauth/#{@link_pending}?" <> URI.encode_query(%{mode: "link", ticket: Udo.Auth.oauth_ticket(@current_user, "link"), return_to: "/orders"})}
                class="mt-3 inline-flex w-full items-center justify-center rounded-lg border border-gray-300 py-2.5 text-sm font-semibold text-gray-800 hover:bg-gray-50"
              >
                Connect {String.capitalize(@link_pending)}
              </a>
            </div>
          </div>
        <% else %>

        <%!-- Checkout Header with Store Info --%>



            <%!-- Header (Centered with exact reference font sizes) --%>
          <div class="mb-8 text-center">
            <div class="flex items-center justify-center gap-3">
              <div :if={@cart && @cart.brand_logo_url} class="w-10 h-10 rounded-xl border border-gray-100 p-1 flex items-center justify-center bg-white shadow-xs flex-shrink-0">
                <img src={@cart.brand_logo_url} alt={@store_name} class="w-full h-full object-contain rounded-lg" />
              </div>
              <h1 class="text-2xl sm:text-3xl font-extrabold tracking-tight text-black">Checkout</h1>
            </div>
            <div class="mx-auto mt-2 h-1 w-12 rounded-full bg-gradient-to-r from-orange-400 to-orange-600"></div>
            <p class="mt-2 text-sm text-gray-600">Ordering from <span class="font-semibold text-orange-600">{@store_name}</span></p>
          </div>

          <div class="grid grid-cols-1 gap-8 lg:grid-cols-3">
            <!-- Left Details -->
            <div class="space-y-4 lg:col-span-2">
              <div class="rounded-2xl bg-white p-4 sm:p-6 shadow-sm border border-gray-100">
                <p class="text-sm font-semibold text-black">Deliver to</p>
                <p class="mt-1 text-sm text-gray-700">{@address}</p>
                <div
                  :if={@address_zone.ok? && zone_notice(@address_zone.result)}
                  role="status"
                  class="mt-3 flex items-start gap-3 rounded-xl bg-orange-50 border border-orange-100 p-3"
                >
                  <svg class="w-5 h-5 text-orange-500 flex-shrink-0 mt-0.5" viewBox="0 0 24 24" fill="currentColor"><path d="M12 2a8 8 0 00-8 8c0 5.4 7 11.5 7.3 11.8a1 1 0 001.4 0C13 21.5 20 15.4 20 10a8 8 0 00-8-8zm0 11a3 3 0 110-6 3 3 0 010 6z" /></svg>
                  <div class="flex-1 min-w-0">
                    <p class="text-sm text-gray-900">{zone_notice(@address_zone.result)}</p>
                    <button type="button" phx-click="change_address" class="mt-1 text-sm font-semibold text-orange-600 hover:text-orange-700">
                      Change address
                    </button>
                  </div>
                </div>
                <button phx-click="toggle_delivery_mode" class="mt-3 text-sm font-semibold text-orange-600 hover:text-orange-700">
                  Switch to <%= if @delivery_mode == "delivery", do: "pickup", else: "delivery" %>
                </button>
              </div>

              <!-- Delivery Speed Section -->
              <div class="rounded-2xl bg-white p-4 sm:p-6 shadow-sm border border-gray-100">
               <p class="mb-3 text-sm font-semibold text-black">Delivery speed</p>

                <div class="space-y-2.5">
                  <button
                        type="button"
                        phx-click="open_delivery_speed_modal"
                        phx-value-speed="standard"
                        class={[
                          "flex w-full cursor-pointer items-center justify-between rounded-xl border-2 px-4 py-3 transition text-left focus:outline-none",
                          @speed == "standard" && "border-orange-500 bg-orange-50/60 ring-2 ring-orange-500/20",
                          @speed != "standard" && "border-gray-200 bg-white hover:border-gray-300"
                        ]}
                      >
                        <div class="flex items-center gap-3">
                          <div>
                            <div class="flex items-center gap-2">
                              <span class="text-sm font-semibold text-black">Standard</span>
                              <span class="inline-flex items-center rounded-full bg-green-100 px-2 py-0.5 text-[10px] font-bold text-green-700">
                                Fast
                              </span>
                            </div>
                            <p class="mt-0.5 text-xs text-gray-500">Delivered within few hours</p>
                          </div>
                        </div>
                        <span class="text-sm font-semibold text-black">Free</span>
                      </button>
                </div>
              </div>





              <form id="checkout-switch-form" action={~p"/session"} method="post" phx-trigger-action={not is_nil(@switch_token)}>
                <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
                <input type="hidden" name="login_token" value={@switch_token} />
                <input type="hidden" name="method" value="phone" />
                <input type="hidden" name="return_to" value="/checkout" />
              </form>

              <div :if={is_nil(@current_user)} class="rounded-2xl bg-white p-6 shadow-sm border border-gray-100">
                <p class="text-sm font-semibold text-black">Log in to check out</p>
                <p class="mt-1 text-sm text-gray-600">Use your phone, Google or Apple.</p>
                <button type="button" phx-click="open_signin" class="mt-3 w-full rounded-xl bg-orange-500 py-3 text-sm font-bold text-white hover:bg-orange-600 cursor-pointer">
                  Log in
                </button>
              </div>

              <div :if={@current_user && @phone_stage != :done} class="rounded-2xl bg-white p-6 shadow-sm border border-gray-100">
                <p class="text-sm font-semibold text-black">Your phone number</p>
                <p class="mt-1 text-sm text-gray-600">Your shopper uses it to reach you about this order.</p>

                <.form :if={@phone_stage == :enter} for={%{}} phx-submit="phone_send" class="mt-3 flex gap-2">
                  <input type="tel" name="phone" id="checkout-phone" phx-hook="PhoneMask" maxlength="12" placeholder="202-334-3333"
                    class="flex-1 rounded-xl border border-gray-300 px-4 py-3 outline-none focus:border-black" />
                  <button type="submit" class="rounded-xl bg-orange-500 px-5 text-sm font-bold text-white hover:bg-orange-600 cursor-pointer">Send code</button>
                </.form>

                <.form :if={@phone_stage == :code} for={%{}} phx-submit="phone_verify" class="mt-3">
                  <p class="text-xs text-gray-500">Code sent to {@phone_input}.
                    <button type="button" phx-click="phone_back" class="font-semibold text-orange-600 cursor-pointer">Change</button>
                  </p>
                  <div class="mt-2 flex gap-2">
                    <input type="text" name="code" inputmode="numeric" maxlength="6" autocomplete="one-time-code" placeholder="123456"
                      class="flex-1 rounded-xl border border-gray-300 px-4 py-3 tracking-widest outline-none focus:border-black" />
                    <button type="submit" class="rounded-xl bg-orange-500 px-5 text-sm font-bold text-white hover:bg-orange-600 cursor-pointer">Verify</button>
                  </div>
                </.form>

                <div :if={@phone_stage == :other_account} class="mt-3">
                  <p class="text-sm text-gray-900">You already have an account with this number. We'll use that one.</p>
                  <button type="button" phx-click="use_other_account" class="mt-3 w-full rounded-xl bg-orange-500 py-3 text-sm font-bold text-white hover:bg-orange-600 cursor-pointer">
                    Continue
                  </button>
                </div>

                <div :if={@phone_stage == :kept_both} class="mt-3">
                  <p class="text-sm text-gray-900">
                    Your other account has data.
                    <%= if email = Udo.support_email() do %>
                      Please <a href={"mailto:" <> email} class="font-semibold text-orange-600 underline">email us</a> to join them.
                    <% else %>
                      Please contact us to join them.
                    <% end %>
                  </p>
                  <button type="button" phx-click="switch_account" class="mt-3 w-full rounded-xl bg-orange-500 py-3 text-sm font-bold text-white hover:bg-orange-600 cursor-pointer">
                    Continue with that account
                  </button>
                </div>

                <p :if={@phone_message} class="mt-3 text-sm font-medium text-red-600">{@phone_message}</p>
              </div>

              <div class="rounded-2xl bg-white p-4 sm:p-6 shadow-sm border border-gray-100">
                <p class="mb-3 text-sm font-semibold text-black">Payment</p>
                <%= if @payment do %>
                  <p class="mb-4 rounded-xl bg-orange-50 px-3 py-2 text-xs text-gray-700">
                    We'll hold up to <span class="font-semibold">${@payment.hold_amount}</span> on your card.
                    You're only charged for what we deliver.
                  </p>
                  <%!-- Stripe owns this subtree (its card iframe); one element per hold. --%>
                  <div
                    id={"stripe-payment-#{@payment.payment_intent_id}"}
                    phx-hook="StripePayment"
                    phx-update="ignore"
                    data-publishable-key={@payment.publishable_key}
                    data-client-secret={@payment.client_secret}
                    data-return-url={url(~p"/checkout/complete")}
                    data-email={stripe_prefill(@current_user).email}
                    data-phone={stripe_prefill(@current_user).phone}
                  >
                    <div data-payment-element></div>
                  </div>
                <% else %>
                  <p class="text-sm text-gray-600">You'll enter your card on the next step.</p>
                <% end %>
                <p :if={@payment_error} class="mt-3 text-sm font-medium text-red-600">{@payment_error}</p>
              </div>

            </div>

            <!-- Right Summary -->
            <div class="space-y-4">
              <div class="rounded-2xl bg-white p-4 sm:p-6 shadow-sm border border-gray-100">

               <div :if={@unavailable_items != []} class="mb-4 rounded-xl border border-red-200 bg-red-50 p-3 text-sm text-red-700">
                  <p class="font-semibold">No longer available: {Enum.map_join(@unavailable_items, ", ", & &1.name)}</p>
                  <button type="button" phx-click="remove_unavailable" class="mt-2 font-bold underline cursor-pointer">
                    Remove unavailable items
                  </button>
                </div>
               <button
                  :if={is_nil(@payment)}
                  phx-click="start_payment"
                  disabled={@unavailable_items != [] or @tax_status != :ready or is_nil(@current_user) or @phone_stage != :done}
                  class="mt-0 w-full rounded-xl bg-orange-500 py-3.5 text-base font-bold text-white shadow-lg shadow-orange-500/20 hover:bg-orange-600 transition cursor-pointer disabled:opacity-40 disabled:cursor-not-allowed"
                >
                  Continue to payment
                </button>
               <button
                  :if={@payment}
                  phx-click="pay"
                  disabled={@paying}
                  class="mt-0 w-full rounded-xl bg-orange-500 py-3.5 text-base font-bold text-white shadow-lg shadow-orange-500/20 hover:bg-orange-600 transition cursor-pointer disabled:opacity-60 disabled:cursor-wait"
                >
                  {if @paying, do: "Processing…", else: "Pay & place order"}
                </button>
                <p :if={@food_store?} id="restaurant-cancel-rule" class="mt-2 text-center text-xs text-gray-500">
                  You can cancel until the restaurant starts your order.
                </p>

                <h2 class="text-base font-bold text-black mb-4 pt-4">Order Summary</h2>



                <div class="space-y-2 text-sm">
                  <div class="flex justify-between text-gray-700">
                    <span>Subtotal ({@item_count} items)</span>
                    <span>${Float.round(@subtotal, 2)}</span>
                  </div>
                  <div class="flex justify-between text-gray-700">
                    <span>Delivery fee</span>
                    <span><%= if @delivery_fee == 0, do: "Free", else: "$#{Float.round(@delivery_fee, 2)}" %></span>
                  </div>
                  <div class="flex justify-between text-gray-700">
                    <span>Service fee</span>
                    <span>${Float.round(@service_fee, 2)}</span>
                  </div>
                  <div class="flex justify-between text-gray-700">
                    <span>Tax</span>
                    <span id="checkout-tax">{money_or_status(@taxes, @tax_status)}</span>
                  </div>
                  <p :if={@tax_status == :error and @payment_error} id="checkout-tax-error" class="text-xs text-red-600">{@payment_error}</p>
                </div>

                <!-- Tip Your Shopper Section -->
                <div class="mt-6 border-t border-gray-100 pt-4">
                  <p class="text-sm font-bold text-black">Tip your shopper</p>
                  <p class="mt-0.5 mb-3 text-xs text-gray-500">Goes 100% to your shopper.</p>

                  <div class="grid grid-cols-3 sm:grid-cols-5 gap-1.5">
                    <%= for pct <- [15, 20, 30] do %>
                      <button
                        phx-click="update_tip"
                        phx-value-tip={pct}
                        class={[
                          "flex cursor-pointer flex-col items-center justify-center rounded-xl border py-2.5 text-xs font-semibold transition",
                          @tip_pct == pct && "border-orange-500 bg-orange-500 text-white",
                          @tip_pct != pct && "border-gray-200 bg-white text-gray-700 hover:border-orange-400"
                        ]}
                      >
                        <span>{pct}%</span>
                        <span class={[
                          "text-[10px]",
                          @tip_pct == pct && "text-white/90",
                          @tip_pct != pct && "text-gray-400"
                        ]}>
                          ${Float.round(@subtotal * (pct / 100), 2)}
                        </span>
                      </button>
                    <% end %>

                    <button
                      phx-click="update_tip"
                      phx-value-tip="custom"
                      class={[
                        "flex cursor-pointer flex-col items-center justify-center rounded-xl border py-2.5 text-xs font-semibold transition",
                        @tip_pct == "custom" && "border-orange-500 bg-orange-500 text-white",
                        @tip_pct != "custom" && "border-gray-200 bg-white text-gray-700 hover:border-orange-400"
                      ]}
                    >
                      <span>Custom</span>
                      <span class={[
                        "text-[10px]",
                        @tip_pct == "custom" && "text-white/90",
                        @tip_pct != "custom" && "text-gray-400"
                      ]}>
                        ${Float.round(@custom_tip_amount, 2)}
                      </span>
                    </button>

                    <button
                      phx-click="update_tip"
                      phx-value-tip="0"
                      class={[
                        "flex cursor-pointer flex-col items-center justify-center rounded-xl border py-2.5 text-xs font-semibold transition",
                        @tip_pct == 0 && "border-orange-500 bg-orange-500 text-white",
                        @tip_pct != 0 && "border-gray-200 bg-white text-gray-700 hover:border-orange-400"
                      ]}
                    >
                      <span>No tip</span>
                      <span class={[
                        "text-[10px]",
                        @tip_pct == 0 && "text-white/90",
                        @tip_pct != 0 && "text-gray-400"
                      ]}>
                        $0.00
                      </span>
                    </button>
                  </div>

                  <%= if @tip_pct == "custom" do %>
                    <div class="mt-3 flex items-center gap-2">
                      <span class="text-sm font-semibold text-gray-600">$</span>
                      <input
                        type="number"
                        min="0"
                        step="0.01"
                        phx-change="custom_tip_change"
                        value={@custom_tip_amount}
                        class="w-28 rounded-lg border border-gray-300 px-3 py-1.5 text-sm focus:ring-2 focus:ring-orange-500 focus:outline-none"
                      />
                    </div>
                  <% end %>
                </div>

                <div class="mt-4 flex justify-between border-t border-gray-100 pt-4 text-base font-extrabold text-black">
                  <span>Total</span>
                  <span id="checkout-total">{money_or_status(@total, @tax_status)}</span>
                </div>



                <!-- Privacy & Consent Notice -->
                <div class="mt-6 border-t border-gray-100 pt-4 text-xs text-gray-500 space-y-2">
                  <label class="flex cursor-pointer items-start gap-2">
                    <input
                      type="checkbox"
                      phx-click="toggle_consent"
                      checked={@share_consent}
                      class="mt-0.5 h-4 w-4 rounded border-gray-300 text-orange-500 focus:ring-orange-500"
                    />
                    <span>
                      Share your name, contact details, delivery address and order history with <span class="font-semibold">{@store_name}</span> to better tailor your shopping experience.
                    </span>
                  </label>
                  <p class="text-[11px]">
                    {@store_name} will use your information in accordance with {@store_name}'s Privacy Notice. Opt out of sharing your personal data with {@store_name} by unchecking the box.
                  </p>

                  <div class="max-h-48 space-y-2 overflow-y-auto pr-1 text-[11px] leading-relaxed text-gray-500 border-t border-gray-100 pt-3">
                    <p>
                      <span class="font-semibold text-gray-700">Promotions:</span> Promotions are estimates, not guaranteed, and may depend on item and promotion availability in store. You will be charged the in-store price for available items in your cart.
                    </p>
                    <p>
                      <span class="font-semibold text-gray-700">Pricing transparency:</span> Prices may be lower in store. The Merchant determines prices in the app and in the Merchant's store. The prices you see in the app ("In-App Price") may be different from the prices in the Merchant's store ("In-Store Price"). You will only pay the In-App Price (displayed above).
                    </p>
                    <p>
                      <span class="font-semibold text-gray-700">Delivery responsibility:</span> If you're not around when the delivery person arrives, they'll leave your order at the door. By placing your order, you agree to take full responsibility for it once it's delivered. Orders containing alcohol or other restricted items may not be eligible for leave at door and will be returned to the store if you are not available.
                    </p>
                    <p>
                      <span class="font-semibold text-gray-700">Estimated pricing & substitutions:</span> We'll put a hold on your card for up to the order total to account for replacements or actual weight of items. Your shopper will send you replacement options and select an item of similar price and quality if you do not respond. You will see the final charge on your receipt.
                    </p>
                    <p>
                      <span class="font-semibold text-gray-700">Replacement cost caps:</span> For a "Replace with any similar item" replacement, you'll pay for the cost of the substitute item selected by your shopper. The price difference is capped at the greater of either $5.00 or 30% above the original item's price. Adjust your replacement preferences anytime on the item's detail page.
                    </p>
                    <p>
                      <span class="font-semibold text-gray-700">Fulfillment location:</span> Your order may be fulfilled by another location of the same brand. While fees or promotions may vary, the total basket price will always be the same or less.
                    </p>
                  </div>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    """
  end
end
