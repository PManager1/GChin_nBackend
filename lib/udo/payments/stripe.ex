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
  def refund(id, amount_cents, key) do
    case raw_request(:post, "/refunds", form: [{"payment_intent", id}, {"amount", amount_cents}], idempotency_key: key) do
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

  # MARK: HTTP

  defp request(method, path, opts \\ []) do
    with {:ok, body} <- raw_request(method, path, opts), do: {:ok, intent(body)}
  end

  defp raw_request(method, path, opts) do
    with {:ok, secret} <- secret_key() do
      {key, opts} = Keyword.pop(opts, :idempotency_key)
      headers = if key, do: [{"idempotency-key", key}], else: []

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
      created: body["created"] || 0
    }
  end

  defp encode(id), do: URI.encode_www_form(to_string(id))
end
