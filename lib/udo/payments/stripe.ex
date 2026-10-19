defmodule Udo.Payments.Stripe do
  @moduledoc """
  Stripe PaymentIntents over its REST API (form-encoded, `Req`).

  Holds use `capture_method: manual` and cards only, so 3-D Secure stays in
  Stripe's own modal (no redirect away from the app or page).

  Keys come from `config :udo, :stripe` (`STRIPE_SECRET_KEY`). Tests stub the
  HTTP layer with `Req.Test` via `config :udo, :stripe_req_options`.
  """
  @behaviour Udo.Payments.Adapter

  @base_url "https://api.stripe.com/v1"

  @impl true
  def create_intent(amount_cents, metadata, opts \\ []) do
    form =
      [
        {"amount", amount_cents},
        {"currency", "usd"},
        {"capture_method", "manual"},
        {"payment_method_types[]", "card"}
      ] ++ Enum.map(metadata, fn {k, v} -> {"metadata[#{k}]", to_string(v)} end)

    request(:post, "/payment_intents", form: form, idempotency_key: opts[:idempotency_key])
  end

  @impl true
  def retrieve_intent(id), do: request(:get, "/payment_intents/#{encode(id)}")

  @impl true
  def capture_intent(id, amount_cents, key) do
    request(:post, "/payment_intents/#{encode(id)}/capture",
      form: [{"amount_to_capture", amount_cents}],
      idempotency_key: key
    )
  end

  @impl true
  def cancel_intent(id, key), do: request(:post, "/payment_intents/#{encode(id)}/cancel", form: [], idempotency_key: key)

  @impl true
  def refund(id, amount_cents, key, metadata) do
    form = [{"payment_intent", id}, {"amount", amount_cents}] ++ metadata_form(metadata)

    case raw_request(:post, "/refunds", form: form, idempotency_key: key) do
      {:ok, body} -> {:ok, body}
      error -> error
    end
  end

  @impl true
  def search_intents(query) do
    case raw_request(:get, "/payment_intents/search", params: [query: query, limit: 100]) do
      {:ok, %{"data" => intents}} -> {:ok, Enum.map(intents, &intent/1)}
      {:ok, _other} -> {:ok, []}
      error -> error
    end
  end

  # MARK: Saved cards

  @impl true
  def create_customer(metadata, key) do
    form = Enum.map(metadata, fn {k, v} -> {"metadata[#{k}]", to_string(v)} end)

    with {:ok, body} <- raw_request(:post, "/customers", form: form, idempotency_key: key), do: {:ok, %{id: body["id"]}}
  end

  @impl true
  def attach_card(pm_id, customer_id) do
    with {:ok, body} <- raw_request(:post, "/payment_methods/#{encode(pm_id)}/attach", form: [{"customer", customer_id}]),
         do: {:ok, card(body)}
  end

  @impl true
  def detach_card(pm_id) do
    with {:ok, body} <- raw_request(:post, "/payment_methods/#{encode(pm_id)}/detach", form: []), do: {:ok, card(body)}
  end

  @impl true
  def delete_customer(customer_id) do
    with {:ok, _} <- raw_request(:delete, "/customers/#{encode(customer_id)}", []), do: :ok
  end

  defp card(body) do
    c = body["card"] || %{}
    %{id: body["id"], brand: c["brand"], last4: c["last4"], exp_month: c["exp_month"], exp_year: c["exp_year"]}
  end

  # MARK: Tax
  #
  # Items and the service fee are line items; the delivery fee is Stripe's `shipping_cost`,
  # so each state's rule for taxing delivery applies. Tax is added on top or included as the
  # request's `tax_behavior` says (the country setting, `Udo.Payments.tax_behavior/1`).
  # No retries here: a slow tax call must fail fast, and the caller decides what to show.

  # The address Stripe can't place for tax (bad or incomplete).
  @bad_address_codes ~w(customer_tax_location_invalid tax_location_invalid postal_code_invalid)

  # One line-items page is at most 100 (Stripe's max); 50 pages is 5,000 lines, far past any cart.
  @tax_page_size 100
  @tax_max_pages 50

  @impl true
  def calculate_tax(%{lines: lines, address: address} = request, opts \\ []) do
    form =
      [{"currency", "usd"}, {"customer_details[address_source]", "shipping"}] ++
        address_form(address) ++
        (lines |> Enum.with_index() |> Enum.flat_map(&line_form(&1, behavior(request)))) ++
        shipping_form(request[:shipping], behavior(request))

    case raw_request(:post, "/tax/calculations", tax_opts(opts, form: form)) do
      {:ok, body} -> {:ok, tax_calculation(body)}
      {:error, {:stripe, code, _message}} when code in @bad_address_codes -> {:error, :bad_address}
      error -> error
    end
  end

  @impl true
  def tax_line_items(calculation_id, opts \\ []), do: tax_line_page(calculation_id, opts, nil, [], 0)

  defp tax_line_page(_id, _opts, _after, _acc, @tax_max_pages), do: {:error, {:stripe, "too_many_pages", nil}}

  defp tax_line_page(id, opts, after_id, acc, page) do
    params = [limit: opts[:page_size] || @tax_page_size] ++ if(after_id, do: [starting_after: after_id], else: [])

    case raw_request(:get, "/tax/calculations/#{encode(id)}/line_items", tax_opts(opts, params: params)) do
      {:ok, %{"data" => data} = body} ->
        acc = acc ++ Enum.map(data, &%{ref: &1["reference"], amount_cents: &1["amount"] || 0, tax_cents: &1["amount_tax"] || 0})

        case {body["has_more"], List.last(data)} do
          {true, %{"id" => last}} -> tax_line_page(id, opts, last, acc, page + 1)
          _ -> {:ok, acc}
        end

      {:ok, _other} ->
        {:error, {:stripe, "bad_response", nil}}

      error ->
        error
    end
  end

  defp tax_opts(opts, extra), do: [receive_timeout: opts[:timeout] || 5_000, retry: false] ++ extra

  defp address_form(address) do
    for {key, value} <- [line1: address[:line1], city: address[:city], state: address[:state],
                         postal_code: address[:postal_code], country: address[:country] || "US"],
        value not in [nil, ""],
        do: {"customer_details[address][#{key}]", value}
  end

  defp behavior(request), do: request[:tax_behavior] || "exclusive"

  defp line_form({line, i}, behavior) do
    [
      {"line_items[#{i}][amount]", line.amount_cents},
      {"line_items[#{i}][reference]", line.ref},
      {"line_items[#{i}][tax_behavior]", behavior}
    ] ++ if(line[:tax_code], do: [{"line_items[#{i}][tax_code]", line.tax_code}], else: [])
  end

  defp shipping_form(%{amount_cents: cents} = shipping, behavior) when cents > 0 do
    [{"shipping_cost[amount]", cents}, {"shipping_cost[tax_behavior]", behavior}] ++
      if(shipping[:tax_code], do: [{"shipping_cost[tax_code]", shipping.tax_code}], else: [])
  end

  defp shipping_form(_shipping, _behavior), do: []

  defp tax_calculation(body) do
    %{
      id: body["id"],
      tax_cents: body["tax_amount_exclusive"] || 0,
      shipping_tax_cents: get_in(body, ["shipping_cost", "amount_tax"]) || 0,
      expires_at: body["expires_at"],
      breakdown: Enum.map(body["tax_breakdown"] || [], &breakdown_row/1)
    }
  end

  # Recording and reversing (Step 5). A transaction is the tax report's record of a sale; a
  # reversal takes part of it back after a refund. Both carry an idempotency key.

  @impl true
  def record_tax(calculation_id, reference, key) do
    form = [{"calculation", calculation_id}, {"reference", reference}]

    case raw_request(:post, "/tax/transactions/create_from_calculation", form: form, idempotency_key: key) do
      {:ok, body} -> {:ok, %{id: body["id"]}}
      error -> error
    end
  end

  # Always `mode=partial` with a negative `flat_amount` (the amount back, tax included): Stripe
  # spreads it over what's left. A `full` reversal after partial ones would reverse twice.
  @impl true
  def reverse_tax(transaction_id, reference, flat_cents, key) when flat_cents > 0 do
    form = [{"mode", "partial"}, {"original_transaction", transaction_id}, {"reference", reference},
            {"flat_amount", -flat_cents}]

    case raw_request(:post, "/tax/transactions/create_reversal", form: form, idempotency_key: key) do
      {:ok, body} -> {:ok, %{id: body["id"]}}
      error -> error
    end
  end

  @impl true
  def list_refunds(intent_id), do: refund_page(intent_id, nil, [], 0)

  defp refund_page(_id, _after, _acc, @tax_max_pages), do: {:error, {:stripe, "too_many_pages", nil}}

  defp refund_page(id, after_id, acc, page) do
    params = [payment_intent: id, limit: @tax_page_size] ++ if(after_id, do: [starting_after: after_id], else: [])

    case raw_request(:get, "/refunds", params: params) do
      {:ok, %{"data" => data} = body} ->
        acc = acc ++ Enum.map(data, &%{id: &1["id"], amount: &1["amount"] || 0, status: &1["status"], created: &1["created"] || 0,
                                        metadata: &1["metadata"] || %{}})

        case {body["has_more"], List.last(data)} do
          {true, %{"id" => last}} -> refund_page(id, last, acc, page + 1)
          _ -> {:ok, acc}
        end

      {:ok, _other} ->
        {:error, {:stripe, "bad_response", nil}}

      error ->
        error
    end
  end

  # What the admin page shows for each part of the tax ("Not registered here" comes from taxability_reason).
  defp breakdown_row(row) do
    rate = row["tax_rate_details"] || %{}

    %{"amount_cents" => row["amount"] || 0, "taxable_cents" => row["taxable_amount"] || 0,
      "reason" => row["taxability_reason"], "rate" => rate["percentage_decimal"], "state" => rate["state"],
      "type" => rate["tax_type"]}
  end

  # MARK: Worker payouts (Connect Express)
  #
  # Calls made "as" a worker's account (its balance, its payouts) send the `Stripe-Account`
  # header (`stripe_account:` option). Everything else is on the platform account.

  @impl true
  def create_account(metadata, key) do
    form =
      [{"type", "express"}, {"country", "US"}, {"capabilities[transfers][requested]", "true"},
       {"business_type", "individual"}] ++ Enum.map(metadata, fn {k, v} -> {"metadata[#{k}]", to_string(v)} end)

    with {:ok, body} <- raw_request(:post, "/accounts", form: form, idempotency_key: key), do: {:ok, %{id: body["id"]}}
  end

  @impl true
  def retrieve_account(id) do
    with {:ok, body} <- raw_request(:get, "/accounts/#{encode(id)}", []) do
      {:ok, %{id: body["id"], payouts_enabled: body["payouts_enabled"] == true,
              details_submitted: body["details_submitted"] == true,
              disabled_reason: get_in(body, ["requirements", "disabled_reason"])}}
    end
  end

  @impl true
  def create_account_link(id, refresh_url, return_url) do
    form = [{"account", id}, {"refresh_url", refresh_url}, {"return_url", return_url}, {"type", "account_onboarding"}]

    with {:ok, body} <- raw_request(:post, "/account_links", form: form), do: {:ok, %{url: body["url"]}}
  end

  @impl true
  def create_login_link(id) do
    with {:ok, body} <- raw_request(:post, "/accounts/#{encode(id)}/login_links", form: []), do: {:ok, %{url: body["url"]}}
  end

  @impl true
  def create_transfer(transfer, key) do
    form =
      [{"amount", transfer.amount_cents}, {"currency", "usd"}, {"destination", transfer.destination},
       {"transfer_group", transfer.transfer_group}] ++
        if(transfer[:source_transaction], do: [{"source_transaction", transfer.source_transaction}], else: []) ++
        metadata_form(transfer[:metadata])

    with {:ok, body} <- raw_request(:post, "/transfers", form: form, idempotency_key: key),
         do: {:ok, %{id: body["id"], amount: body["amount"] || 0}}
  end

  # One order has at most a few transfers: one page is enough.
  @impl true
  def list_transfers(group) do
    case raw_request(:get, "/transfers", params: [transfer_group: group, limit: 10]) do
      {:ok, %{"data" => data}} ->
        {:ok, Enum.map(data, &%{id: &1["id"], amount: &1["amount"] || 0, destination: &1["destination"],
                                 reversed: &1["reversed"] == true, metadata: &1["metadata"] || %{}})}

      {:ok, _other} ->
        {:error, {:stripe, "bad_response", nil}}

      error ->
        error
    end
  end

  @impl true
  def reverse_transfer(id, amount_cents, key, metadata) do
    form = [{"amount", amount_cents}] ++ metadata_form(metadata)

    with {:ok, body} <- raw_request(:post, "/transfers/#{encode(id)}/reversals", form: form, idempotency_key: key),
         do: {:ok, %{id: body["id"], amount: body["amount"] || 0}}
  end

  @impl true
  def list_reversals(id) do
    case raw_request(:get, "/transfers/#{encode(id)}/reversals", params: [limit: 100]) do
      {:ok, %{"data" => data}} -> {:ok, Enum.map(data, &%{id: &1["id"], amount: &1["amount"] || 0, metadata: &1["metadata"] || %{}})}
      {:ok, _other} -> {:error, {:stripe, "bad_response", nil}}
      error -> error
    end
  end

  # nil: U-DO's own balance (no Stripe-Account header).
  @impl true
  def account_balance(id) do
    with {:ok, body} <- raw_request(:get, "/balance", stripe_account: id) do
      {:ok, %{available_cents: usd(body["available"]), pending_cents: usd(body["pending"])}}
    end
  end

  @impl true
  def list_payouts(id, limit) do
    case raw_request(:get, "/payouts", params: [limit: limit], stripe_account: id) do
      {:ok, %{"data" => data}} ->
        {:ok, Enum.map(data, &%{id: &1["id"], amount: &1["amount"] || 0, status: &1["status"],
                                 arrival_date: &1["arrival_date"]})}

      {:ok, _other} ->
        {:error, {:stripe, "bad_response", nil}}

      error ->
        error
    end
  end

  defp metadata_form(metadata), do: Enum.map(metadata || %{}, fn {k, v} -> {"metadata[#{k}]", to_string(v)} end)

  defp usd(amounts) when is_list(amounts),
    do: amounts |> Enum.filter(&(&1["currency"] == "usd")) |> Enum.map(&(&1["amount"] || 0)) |> Enum.sum()

  defp usd(_amounts), do: 0

  # MARK: HTTP

  defp request(method, path, opts \\ []) do
    with {:ok, body} <- raw_request(method, path, opts), do: {:ok, intent(body)}
  end

  defp raw_request(method, path, opts) do
    with {:ok, secret} <- secret_key() do
      {key, opts} = Keyword.pop(opts, :idempotency_key)
      {account, opts} = Keyword.pop(opts, :stripe_account)
      headers = if(key, do: [{"idempotency-key", key}], else: []) ++ if(account, do: [{"stripe-account", account}], else: [])

      [method: method, url: @base_url <> path, auth: {:bearer, secret}, headers: headers, receive_timeout: 15_000]
      |> Keyword.merge(opts)
      |> Keyword.merge(Application.get_env(:udo, :stripe_req_options, []))
      |> Req.request()
      |> case do
        {:ok, %Req.Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
        {:ok, %Req.Response{status: status, body: body}} -> {:error, error(status, body)}
        {:error, reason} -> {:error, {:network, reason}}
      end
    end
  end

  defp secret_key do
    case Application.get_env(:udo, :stripe, [])[:secret_key] do
      key when is_binary(key) and key != "" -> {:ok, key}
      _ -> {:error, :not_configured}
    end
  end

  defp error(404, _body), do: :not_found

  defp error(_status, %{"error" => %{} = e}) do
    cond do
      e["code"] == "resource_missing" -> :not_found
      # The key was used before with different params.
      e["type"] == "idempotency_error" -> :idempotency_conflict
      e["code"] == "payment_intent_unexpected_state" -> {:unexpected_state, get_in(e, ["payment_intent", "status"])}
      e["type"] == "card_error" -> {:declined, e["message"]}
      true -> {:stripe, e["code"], e["message"]}
    end
  end

  defp error(status, _body), do: {:stripe, "http_#{status}", nil}

  defp intent(body) do
    %{
      id: body["id"],
      status: body["status"],
      amount: body["amount"] || 0,
      amount_received: body["amount_received"] || 0,
      metadata: body["metadata"] || %{},
      client_secret: body["client_secret"],
      created: body["created"] || 0,
      latest_charge: charge_id(body["latest_charge"])
    }
  end

  # Stripe sends the id, or the whole charge when it's expanded.
  defp charge_id(%{"id" => id}), do: id
  defp charge_id(id) when is_binary(id), do: id
  defp charge_id(_), do: nil

  defp encode(id), do: URI.encode_www_form(to_string(id))
end
