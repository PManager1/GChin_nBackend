defmodule Udo.Payments do
  @moduledoc """
  Card holds for orders (Stripe, test mode until go-live).

  At checkout the customer's card is held for the order total plus a buffer
  (`config :udo, :auth_buffer`), so weighed items and approved replacements
  still fit. Picking can't push the order over that hold. On complete the
  final total is captured (Stripe releases the rest); on cancel the hold is
  released.

  `hold_cents/1` is the one place the hold amount is computed: the same
  function sizes the intent and checks it when the order is placed.
  """

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Udo.{Money, Repo}
  alias Udo.Accounts.Profile
  alias Udo.Orders.Order

  @app "udo"

  def adapter, do: Application.get_env(:udo, :payments_adapter, Udo.Payments.Stripe)

  @doc """
  The key clients confirm the card with. Nil when it's blank or the wrong mode for
  the secret key: the iOS sheet would fail with Stripe's generic "unexpected error".
  """
  def publishable_key(stripe \\ Application.get_env(:udo, :stripe, [])) do
    key = stripe[:publishable_key]

    if is_binary(key) and String.trim(key) != "" and not Udo.Payments.Guard.key_mode_mismatch?(stripe[:secret_key], key),
      do: key
  end

  @doc "Order total in cents (half-up to the cent first)."
  def cents(amount), do: amount |> Money.new() |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()

  @doc "What to hold on the card: total × (1 + buffer), rounded up to the cent."
  def hold_cents(total) do
    total
    |> Money.new()
    |> Decimal.mult(Decimal.add(1, buffer()))
    |> Decimal.mult(100)
    |> Decimal.round(0, :ceiling)
    |> Decimal.to_integer()
  end

  def buffer, do: Application.get_env(:udo, :auth_buffer, "0.15") |> Decimal.new()

  def cents_to_money(cents), do: cents |> Decimal.new() |> Decimal.div(100) |> Money.to_string()

  @doc "Metadata every hold carries; the orphan sweep finds holds by `app`."
  def metadata(user_id, brand_id, cart_ref) do
    %{"app" => @app, "user_id" => to_string(user_id), "brand_id" => to_string(brand_id || ""),
      "cart_id" => to_string(cart_ref || "")}
  end

  @doc "Stripe search for this app's holds that are still uncaptured."
  def held_intents_query, do: ~s(status:"requires_capture" AND metadata["app"]:"#{@app}")

  ## Order payment status

  @doc "Captured, canceled and refunded orders aren't held anymore."
  def payment_ok?(%Order{payment_intent_id: nil}), do: true
  def payment_ok?(%Order{payment_status: status}), do: status == "authorized"

  # Webhooks can arrive out of order; a status only moves forward.
  @rank %{"unpaid" => 0, "requires_payment" => 0, "authorized" => 1, "failed" => 2, "canceled" => 3,
          "captured" => 3, "refunded" => 4}

  def advances?(from, to), do: Map.get(@rank, to, -1) > Map.get(@rank, from || "unpaid", 0)

  @doc "Records a new payment status on the order (no-op unless it moves forward)."
  def put_status(%Order{id: id}, status) do
    Udo.Picking.mutate(id, :payment, fn order ->
      if advances?(order.payment_status, status), do: {:ok, %{payment_status: status}}, else: :noop
    end)
  end

  ## Charging

  @doc """
  Captures the order's final total from the hold; Stripe releases the rest.
  Safe to repeat (same idempotency key; a captured order is done). If the hold
  is gone (canceled or expired), the payment is marked failed and logged so
  someone can follow up with the customer.
  """
  def capture(%Order{payment_intent_id: nil}), do: :ok
  def capture(%Order{payment_status: "captured"}), do: :ok

  # Stripe hasn't given the final tax yet: nothing is charged until it does (Udo.Payments.Tax).
  def capture(%Order{tax_details: %{"todo" => todo}}) when todo in ["final_tax", "fix_address"], do: {:error, :tax_pending}

  def capture(%Order{payment_status: "authorized"} = order) do
    case adapter().capture_intent(order.payment_intent_id, capture_cents(order), "capture:#{order.id}") do
      {:ok, _intent} ->
        put_status(order, "captured")
        Udo.Payments.Tax.record(order.id)
        :ok

      {:error, reason} ->
        sync_after_error(order, :capture, reason)
    end
  end

  def capture(%Order{} = order) do
    Logger.error("[payments] order #{order.order_number} can't be charged: payment is #{order.payment_status}")
    {:error, {:not_capturable, order.payment_status}}
  end

  @doc false
  # What was (or will be) charged: the total with Stripe's tax, or the card hold when that tax
  # put it over (Udo.Picking). Refund reversals count against this.
  def capture_cents(%Order{tax_details: %{"capture_cents" => held}}) when is_integer(held), do: held
  def capture_cents(order), do: cents(order.total_amount)

  ## Releasing a hold

  @doc """
  Releases the hold on a cancelled order. Safe to repeat (same idempotency
  key); if Stripe says the intent is already canceled that counts as done.
  Leaves the status as is on other errors, so the sweeper retries.
  """
  def release(%Order{payment_intent_id: nil}), do: :ok

  def release(%Order{payment_status: "authorized"} = order) do
    case adapter().cancel_intent(order.payment_intent_id, "cancel:#{order.id}") do
      {:ok, _intent} ->
        put_status(order, "canceled")
        :ok

      {:error, reason} ->
        sync_after_error(order, :release, reason)
    end
  end

  def release(_order), do: :ok

  @doc "Cancels a hold no order took (refused order, abandoned checkout). Only the holder's own."
  def release_orphan(intent_id, user_id) do
    with {:ok, %{status: "requires_capture", metadata: %{"user_id" => ^user_id}}} <-
           adapter().retrieve_intent(intent_id) do
      adapter().cancel_intent(intent_id, "cancel:pi:#{intent_id}")
    end
  end

  # After an error, look at the intent itself: a repeat after Stripe's 24-hour
  # idempotency window, or an action in the dashboard, must end, not loop.
  defp sync_after_error(order, action, reason) do
    case adapter().retrieve_intent(order.payment_intent_id) do
      {:ok, %{status: "canceled"}} when action == :release ->
        put_status(order, "canceled")
        :ok

      {:ok, %{status: "succeeded"}} when action == :capture ->
        put_status(order, "captured")
        Udo.Payments.Tax.record(order.id)
        :ok

      {:ok, %{status: "canceled"}} when action == :capture ->
        Logger.error("[payments] order #{order.order_number} was picked but its card hold is gone; collect payment manually")
        put_status(order, "failed")
        {:error, :hold_canceled}

      {:ok, %{status: "succeeded"}} when action == :release ->
        Logger.error("[payments] order #{order.order_number} was cancelled but its payment was captured; refund needed")
        put_status(order, "captured")
        {:error, :already_captured}

      _ ->
        Logger.warning("[payments] #{action} failed for order #{order.order_number}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  ## Saved card (one per user: Account → Wallet)
  #
  # The app makes the PaymentMethod with publishable_key/1 and sends its id here;
  # it's attached to the user's Stripe customer and kept on their profile.

  @doc "The user's saved card as the apps read it (`id, brand, last4, expMonth, expYear`), or nil."
  def saved_card(user_id) do
    case Repo.get(Profile, user_id) do
      %Profile{saved_payment_method: %{"id" => _} = card} -> card
      _ -> nil
    end
  end

  @doc "Attaches a PaymentMethod to the user's customer and makes it their saved card (replacing any old one)."
  def save_card(user_id, pm_id) when is_binary(pm_id) and pm_id != "" do
    profile = Repo.get(Profile, user_id) || %Profile{id: user_id}
    known = profile.stripe_customer_id

    with {:ok, customer} <- customer(user_id, known, pm_id),
         {:ok, customer, card} <- attach(user_id, pm_id, customer, known) do
      old = saved_card(user_id)
      saved = %{"id" => card.id, "brand" => card.brand, "last4" => card.last4, "expMonth" => card.exp_month, "expYear" => card.exp_year}

      %Profile{id: user_id, stripe_customer_id: customer, saved_payment_method: saved}
      |> Repo.insert!(on_conflict: {:replace, [:stripe_customer_id, :saved_payment_method, :updated_at]}, conflict_target: :id)

      if old && old["id"] != card.id, do: detach(old["id"])
      {:ok, saved}
    end
  end

  def save_card(_user_id, _pm_id), do: {:error, :invalid_payment_method}

  @doc "Detaches the saved card and forgets it. A card Stripe no longer has counts as deleted."
  def delete_card(user_id) do
    case saved_card(user_id) do
      nil ->
        :ok

      %{"id" => pm_id} ->
        with :ok <- detach(pm_id) do
          Repo.update_all(from(p in Profile, where: p.id == ^user_id), set: [saved_payment_method: nil])
          :ok
        end
    end
  end

  defp customer(_user_id, known, _pm_id) when is_binary(known) and known != "", do: {:ok, known}

  defp customer(user_id, _known, pm_id) do
    with {:ok, %{id: id}} <- adapter().create_customer(%{"app" => @app, "user_id" => user_id}, "customer:#{user_id}:#{pm_id}"),
         do: {:ok, id}
  end

  # A customer saved under another Stripe account (or deleted) is not found: start a new one once.
  defp attach(user_id, pm_id, customer, known) do
    case adapter().attach_card(pm_id, customer) do
      {:ok, card} ->
        {:ok, customer, card}

      {:error, :not_found} when customer == known ->
        Logger.warning("[payments] saved Stripe customer not found for user #{user_id}; creating a new one")

        with {:ok, fresh} <- customer(user_id, nil, pm_id),
             {:ok, card} <- adapter().attach_card(pm_id, fresh),
             do: {:ok, fresh, card}

      {:error, :not_found} ->
        {:error, :invalid_payment_method}

      error ->
        error
    end
  end

  defp detach(pm_id) do
    case adapter().detach_card(pm_id) do
      {:ok, _} -> :ok
      # Already gone or never attached on this account: nothing left to remove.
      {:error, :not_found} -> :ok
      {:error, {:stripe, "payment_method_unexpected_state", _}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  ## Tax
  #
  # Tax always comes from Stripe Tax. There is no fallback rate: if Stripe can't answer, no
  # order is placed (checkout) and nothing is charged (picking waits in "tax pending").
  # `tax_lines/3` decides what is taxed, `calculate_tax/3` asks Stripe. All money in cents.

  @tax_timeout_ms 5_000
  @tax_cache :udo_tax_cache
  @tax_cache_ttl_s 600
  @tax_cache_max 10_000

  @doc """
  What we ask tax on. Decided only here, so the accountant's answer is a one-place change:
  each item line (its tax code from the store kind), the service fee as a line, and the
  delivery fee as Stripe's shipping cost. The tip is never taxed. Zero-amount lines are left out.

  A line's reference is its position in the order (`"item-0"`, `"item-1"`, ...): line ids are
  new each time the cart is priced, the position is the same for the page, the hold and the order.

  `items` are order lines (`line_total` in dollars), `fees` has `delivery_fee` and
  `service_fee` (dollars), `kind` is `Udo.Payments.Checkout.pricing_kind/1`. Tax codes come
  from `config :udo, :tax_codes`; a missing one means the Stripe account's default.
  """
  def tax_lines(items, fees, kind) do
    codes = Application.get_env(:udo, :tax_codes, %{})
    item_code = if kind == :grocery, do: codes[:grocery], else: codes[:restaurant]

    item_lines =
      items
      |> Enum.with_index()
      |> Enum.map(fn {line, i} -> %{ref: "item-#{i}", amount_cents: cents(line["line_total"] || 0), tax_code: item_code} end)
      |> Enum.reject(&(&1.amount_cents <= 0))

    service = cents(fees[:service_fee] || 0)

    %{
      lines: item_lines ++ if(service > 0, do: [%{ref: "service_fee", amount_cents: service, tax_code: codes[:service_fee]}], else: []),
      shipping: %{amount_cents: cents(fees[:delivery_fee] || 0), tax_code: codes[:delivery]}
    }
  end

  @doc """
  The one function that works out tax: always Stripe Tax. `request` is from `tax_lines/3`;
  `address` is `%{line1, city, state, postal_code, country}` (`Udo.Addresses.tax_address/1`).

  Options: `user_id` (the cache is per user), `timeout` (ms, default 5000), `cache: false`
  (always ask Stripe; "picked" uses it), `limit` (`Udo.Payments.Tax.allow_call/1`: a call that
  would reach Stripe is counted first, and refused over the limit).

  Returns `{:ok, %{tax_cents, shipping_tax_cents, calculation_id, expires_at, breakdown}}`, or:
    * `{:error, :no_address}`: we have no address with a state and ZIP (fix it before asking);
    * `{:error, :bad_address}`: Stripe can't place the address;
    * `{:error, :nothing_to_tax}`: no lines (an empty basket);
    * `{:error, :tax_unavailable}`: Stripe is down, slow or answered something we can't read
      (or quotes are over the hourly cap);
    * `{:error, :too_many_tax_checks}`: over a customer's (or an order's) hourly limit.
  A failed call is never $0: $0 only when Stripe says $0 (a state we aren't registered in).
  """
  def calculate_tax(request, address, opts \\ [])

  def calculate_tax(_request, nil, _opts), do: {:error, :no_address}
  def calculate_tax(%{lines: []}, _address, _opts), do: {:error, :nothing_to_tax}

  def calculate_tax(request, address, opts) do
    with {:ok, behavior} <- tax_behavior(address) do
      stripe_request = %{lines: request.lines, shipping: request[:shipping], address: address, tax_behavior: behavior}
      key = {opts[:user_id], tax_request_hash(stripe_request)}

      case cached_tax(key, opts) do
        {:ok, tax} ->
          {:ok, tax}

        :miss ->
          # Only a call that really reaches Stripe is billed, so only that counts toward the limits.
          with :ok <- Udo.Payments.Tax.allow_call(opts[:limit]) do
            ask_stripe(stripe_request, key, opts)
          end
      end
    end
  end

  defp ask_stripe(stripe_request, key, opts) do
    result = adapter().calculate_tax(stripe_request, timeout: opts[:timeout] || @tax_timeout_ms)
    count_tax_event("calls")

    case result do
      {:ok, %{id: id, tax_cents: tax, shipping_tax_cents: ship} = calc}
      when is_binary(id) and id != "" and is_integer(tax) and tax >= 0 and is_integer(ship) ->
        tax = %{tax_cents: tax, shipping_tax_cents: ship, calculation_id: id, expires_at: calc[:expires_at],
                breakdown: calc[:breakdown] || []}

        put_cached_tax(key, tax)
        {:ok, tax}

      {:error, :bad_address} ->
        {:error, :bad_address}

      # Only the error code: Stripe's message can repeat the address.
      {:error, reason} ->
        Logger.warning("[tax] Stripe Tax unavailable: #{tax_error_code(reason)}")
        {:error, :tax_unavailable}

      {:ok, _unreadable} ->
        Logger.warning("[tax] Stripe Tax answered without an id or amount")
        {:error, :tax_unavailable}
    end
  end

  @doc false
  # The fingerprint of what Stripe is asked (lines, shipping, address, behavior): the cache key,
  # and what a quote's signed answer must match before a hold reuses it.
  def tax_request_hash(stripe_request), do: :crypto.hash(:sha256, :erlang.term_to_binary(stripe_request))

  @doc """
  Whether tax is added on top (`"exclusive"`) or included in the price, by the address's country
  (`config :udo, :tax_behavior`). A country not in the setting can't be taxed: `{:error, :bad_address}`,
  and Stripe isn't asked. The company only serves the US.
  """
  def tax_behavior(address) do
    country = (address[:country] || "US") |> to_string() |> String.upcase()

    case Application.get_env(:udo, :tax_behavior, %{})[country] do
      behavior when behavior in ["exclusive", "inclusive"] -> {:ok, behavior}
      _ -> {:error, :bad_address}
    end
  end

  @doc """
  Checked at boot (`Udo.Application`): our totals add tax on top, so only "exclusive" is
  supported. "inclusive" stops the server from starting until the totals handle it.
  """
  def check_tax_behavior!(settings \\ Application.get_env(:udo, :tax_behavior, %{})) do
    for {country, behavior} <- settings, behavior != "exclusive" do
      raise ArgumentError, "tax_behavior #{inspect(behavior)} for #{country}: only \"exclusive\" is supported by the order totals"
    end

    :ok
  end

  defp tax_error_code({:stripe, code, _message}), do: code
  defp tax_error_code({:network, reason}), do: "network #{inspect(reason)}"
  defp tax_error_code(reason) when is_atom(reason), do: reason
  defp tax_error_code(_reason), do: "other"

  @doc """
  Each line's tax for a calculation (`[%{"ref", "amount_cents", "tax_cents"}]`, every page),
  plus the delivery fee's as `"ref" => "delivery_fee"`. `[]` when any page fails: never part of
  the list (the picking estimate then uses the order's overall Stripe rate).
  """
  def line_taxes(nil, _shipping_tax_cents), do: []

  def line_taxes(calculation_id, shipping_tax_cents) do
    case adapter().tax_line_items(calculation_id, timeout: @tax_timeout_ms) do
      {:ok, items} ->
        Enum.map(items, &%{"ref" => &1.ref, "amount_cents" => &1.amount_cents, "tax_cents" => &1.tax_cents}) ++
          [%{"ref" => "delivery_fee", "tax_cents" => shipping_tax_cents || 0}]

      {:error, reason} ->
        Logger.warning("[tax] couldn't read line taxes for #{calculation_id}: #{tax_error_code(reason)}")
        []
    end
  end

  # Cache: 10 minutes, in memory on each server (lost on deploy). The checkout page and the
  # hold ask for the same request, so the hold reuses the page's calculation: the customer is
  # held for exactly the tax they saw. A hold's calculation is never turned into a Stripe tax
  # transaction (only the one made at "picked" is), so sharing one is safe.

  @doc "Makes the in-memory tax cache (called once, in `Udo.Application`)."
  def init_tax_cache do
    if :ets.whereis(@tax_cache) == :undefined,
      do: :ets.new(@tax_cache, [:named_table, :public, :set, read_concurrency: true, write_concurrency: true])

    :ok
  end

  defp cached_tax(key, opts) do
    oldest = System.os_time(:second) - @tax_cache_ttl_s

    case opts[:cache] != false && :ets.lookup(@tax_cache, key) do
      [{^key, tax, at}] when at > oldest -> {:ok, tax}
      _ -> :miss
    end
  rescue
    ArgumentError -> :miss
  end

  defp put_cached_tax(key, tax) do
    if :ets.info(@tax_cache, :size) >= @tax_cache_max do
      oldest = System.os_time(:second) - @tax_cache_ttl_s
      :ets.select_delete(@tax_cache, [{{:_, :_, :"$1"}, [{:<, :"$1", oldest}], [true]}])
    end

    :ets.insert(@tax_cache, {key, tax, System.os_time(:second)})
  rescue
    ArgumentError -> :ok
  end

  ## Tax counters
  #
  # One `metadata` row per day (`tax_calls:2026-10-11`): real Stripe Tax calls (`calls`) and
  # cart rate-limit hits (`limit_hits`). Bumped atomically, so every server adds to the same
  # row. Written in the background: a database hiccup never fails a tax call.

  @doc "Counts one tax event (`\"calls\"` or `\"limit_hits\"`) in the background."
  def count_tax_event(field) do
    if Application.get_env(:udo, :count_tax_events, true) do
      Task.start(fn ->
        try do
          bump_tax_count(field, Date.utc_today())
        rescue
          e -> Logger.warning("[tax] couldn't count #{field}: #{Exception.message(e)}")
        end
      end)
    end

    :ok
  end

  @doc false
  # The counter write itself (tests call it directly).
  def bump_tax_count(field, date) when field in ["calls", "limit_hits"] do
    Repo.query!(
      """
      INSERT INTO metadata (id, type, data, inserted_at, updated_at)
      VALUES ($1, 'tax_calls', jsonb_build_object($2::text, 1), now(), now())
      ON CONFLICT (id) DO UPDATE
        SET data = metadata.data || jsonb_build_object($2::text, COALESCE((metadata.data->>$2::text)::int, 0) + 1),
            updated_at = now()
      """,
      ["tax_calls:" <> Date.to_iso8601(date), field]
    )

    :ok
  end

  @doc "The day's counts: `%{\"calls\" => n, \"limit_hits\" => k}` (0 when nothing happened)."
  def tax_counts(date \\ Date.utc_today()) do
    data = (Repo.get(Udo.Metadata, "tax_calls:" <> Date.to_iso8601(date)) || %{data: %{}}).data || %{}
    %{"calls" => data["calls"] || 0, "limit_hits" => data["limit_hits"] || 0}
  end

  ## Lookups

  def order_for_intent(intent_id), do: intent_id && Repo.get_by(Order, payment_intent_id: intent_id)
end
