defmodule Udo.Payments.StripeTest do
  use ExUnit.Case, async: true

  alias Udo.Payments.Stripe

  test "a hold sends the idempotency key as Stripe's header, and none without one" do
    test_pid = self()

    Req.Test.stub(Stripe, fn conn ->
      send(test_pid, {:key, Plug.Conn.get_req_header(conn, "idempotency-key")})
      Req.Test.json(conn, %{"id" => "pi_1", "status" => "requires_payment_method", "amount" => 1150})
    end)

    assert {:ok, %{id: "pi_1"}} = Stripe.create_intent(1150, %{"app" => "udo"}, idempotency_key: "intent:u1:abc12345")
    assert_received {:key, ["intent:u1:abc12345"]}

    assert {:ok, %{id: "pi_1"}} = Stripe.create_intent(1150, %{"app" => "udo"}, [])
    assert_received {:key, []}
  end

  test "a reused key with different params is reported as a conflict" do
    Req.Test.stub(Stripe, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{"error" => %{"type" => "idempotency_error", "message" => "Keys for idempotent requests can only be used with the same parameters"}})
    end)

    assert Stripe.create_intent(1150, %{}, idempotency_key: "intent:u1:abc12345") == {:error, :idempotency_conflict}
  end

  test "attaching a card posts the customer and reads the card back" do
    test_pid = self()

    Req.Test.stub(Stripe, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:req, conn.request_path, body})

      Req.Test.json(conn, %{"id" => "pm_1", "card" => %{"brand" => "visa", "last4" => "4242", "exp_month" => 12, "exp_year" => 2034}})
    end)

    assert Stripe.attach_card("pm_1", "cus_1") ==
             {:ok, %{id: "pm_1", brand: "visa", last4: "4242", exp_month: 12, exp_year: 2034}}

    assert_received {:req, "/v1/payment_methods/pm_1/attach", "customer=cus_1"}
  end

  test "a missing customer or card is not_found" do
    Req.Test.stub(Stripe, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{"error" => %{"code" => "resource_missing", "param" => "customer", "message" => "No such customer"}})
    end)

    assert Stripe.attach_card("pm_1", "cus_other_account") == {:error, :not_found}
  end

  describe "worker payouts" do
    test "a transfer from the order's charge sends the source; a top-up doesn't" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:req, conn.request_path, URI.decode_query(body), Plug.Conn.get_req_header(conn, "idempotency-key")})
        Req.Test.json(conn, %{"id" => "tr_1", "amount" => 950})
      end)

      transfer = %{amount_cents: 950, destination: "acct_1", source_transaction: "ch_1", transfer_group: "order_1",
                   metadata: %{"order_id" => "1"}}

      assert {:ok, %{id: "tr_1", amount: 950}} = Stripe.create_transfer(transfer, "payout:1")
      assert_received {:req, "/v1/transfers", form, ["payout:1"]}
      assert form["source_transaction"] == "ch_1"
      assert form["metadata[order_id]"] == "1"

      assert {:ok, _} = Stripe.create_transfer(%{transfer | source_transaction: nil}, "topup:1:t")
      assert_received {:req, "/v1/transfers", form, ["topup:1:t"]}
      refute Map.has_key?(form, "source_transaction")
    end

    test "a worker's balance is read as their account; U-DO's own without the header" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        send(test_pid, {:account, Plug.Conn.get_req_header(conn, "stripe-account")})

        Req.Test.json(conn, %{"available" => [%{"amount" => 300, "currency" => "usd"}, %{"amount" => 9, "currency" => "eur"}],
                              "pending" => [%{"amount" => 50, "currency" => "usd"}]})
      end)

      assert {:ok, %{available_cents: 300, pending_cents: 50}} = Stripe.account_balance("acct_1")
      assert_received {:account, ["acct_1"]}

      assert {:ok, _} = Stripe.account_balance(nil)
      assert_received {:account, []}
    end
  end

  describe "tax" do
    @address %{line1: "1600 Pennsylvania Ave NW", city: "Washington", state: "DC", postal_code: "20500", country: "US"}

    test "a calculation sends items and the service fee as lines and delivery as shipping, all in cents" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:req, conn.request_path, URI.decode_query(body)})

        Req.Test.json(conn, %{"id" => "taxcalc_1", "tax_amount_exclusive" => 64, "expires_at" => 1_900_000_000,
          "shipping_cost" => %{"amount_tax" => 30},
          "tax_breakdown" => [%{"amount" => 64, "taxable_amount" => 1063, "taxability_reason" => "standard_rated",
            "tax_rate_details" => %{"percentage_decimal" => "6.0", "state" => "DC", "tax_type" => "sales_tax"}}]})
      end)

      request = %{
        lines: [%{ref: "L1", amount_cents: 913, tax_code: "txcd_40060003"}, %{ref: "service_fee", amount_cents: 150, tax_code: nil}],
        shipping: %{amount_cents: 500, tax_code: nil},
        address: @address
      }

      assert {:ok, %{id: "taxcalc_1", tax_cents: 64, shipping_tax_cents: 30, expires_at: 1_900_000_000,
                     breakdown: [%{"rate" => "6.0", "state" => "DC", "reason" => "standard_rated"}]}} =
               Stripe.calculate_tax(request)

      assert_received {:req, "/v1/tax/calculations", form}
      assert form["currency"] == "usd"
      assert form["customer_details[address_source]"] == "shipping"
      assert form["customer_details[address][postal_code]"] == "20500"
      assert form["customer_details[address][state]"] == "DC"
      assert form["line_items[0][amount]"] == "913"
      assert form["line_items[0][tax_code]"] == "txcd_40060003"
      assert form["line_items[0][tax_behavior]"] == "exclusive"
      assert form["line_items[1][reference]"] == "service_fee"
      # No code: the account's default code applies.
      refute Map.has_key?(form, "line_items[1][tax_code]")
      assert form["shipping_cost[amount]"] == "500"
      # The tip is never sent, and nothing asks Stripe to expand (and cut off) the line items.
      refute Enum.any?(Map.keys(form), &(&1 =~ "tip" or &1 =~ "expand"))
    end

    test "no delivery fee, no shipping cost" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:form, URI.decode_query(body)})
        Req.Test.json(conn, %{"id" => "taxcalc_2", "tax_amount_exclusive" => 0})
      end)

      assert {:ok, %{tax_cents: 0, shipping_tax_cents: 0, breakdown: []}} =
               Stripe.calculate_tax(%{lines: [%{ref: "L1", amount_cents: 100}], shipping: %{amount_cents: 0}, address: @address})

      assert_received {:form, form}
      refute Map.has_key?(form, "shipping_cost[amount]")
    end

    test "an address Stripe can't place is bad_address; anything else is the usual error" do
      Req.Test.stub(Stripe, fn conn ->
        conn
        |> Plug.Conn.put_status(400)
        |> Req.Test.json(%{"error" => %{"type" => "invalid_request_error", "code" => "customer_tax_location_invalid",
                                          "message" => "We could not determine the customer's tax location"}})
      end)

      assert Stripe.calculate_tax(%{lines: [%{ref: "L1", amount_cents: 100}], address: @address}) == {:error, :bad_address}

      Req.Test.stub(Stripe, fn conn -> conn |> Plug.Conn.put_status(500) |> Req.Test.json(%{}) end)
      assert {:error, {:stripe, "http_500", _}} = Stripe.calculate_tax(%{lines: [%{ref: "L1", amount_cents: 100}], address: @address})

      Req.Test.stub(Stripe, &Req.Test.transport_error(&1, :timeout))
      assert {:error, {:network, _}} = Stripe.calculate_tax(%{lines: [%{ref: "L1", amount_cents: 100}], address: @address})
    end

    # 25 lines, 10 per page: Stripe's default page is 10, so a big grocery cart is several pages.
    defp stub_line_pages(fail_after \\ nil) do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        query = URI.decode_query(conn.query_string)
        send(test_pid, {:page, query})
        start = (query["starting_after"] || "li_0") |> String.replace("li_", "") |> String.to_integer()

        if fail_after && start >= fail_after do
          conn |> Plug.Conn.put_status(500) |> Req.Test.json(%{})
        else
          ids = Enum.to_list((start + 1)..min(start + 10, 25))
          Req.Test.json(conn, %{"has_more" => List.last(ids) < 25,
            "data" => Enum.map(ids, &%{"id" => "li_#{&1}", "reference" => "L#{&1}", "amount" => 100, "amount_tax" => 6})})
        end
      end)
    end

    test "a 25-line calculation is read over every page" do
      stub_line_pages()

      assert {:ok, lines} = Stripe.tax_line_items("taxcalc_1", page_size: 10)
      assert length(lines) == 25
      assert Enum.map(lines, & &1.ref) == Enum.map(1..25, &"L#{&1}")
      assert hd(lines) == %{ref: "L1", amount_cents: 100, tax_cents: 6}

      assert_received {:page, %{"limit" => "10"} = first}
      refute Map.has_key?(first, "starting_after")
      assert_received {:page, %{"starting_after" => "li_10"}}
      assert_received {:page, %{"starting_after" => "li_20"}}
      refute_received {:page, _}
    end

    test "the default page is Stripe's max, 100" do
      stub_line_pages()
      assert {:ok, _lines} = Stripe.tax_line_items("taxcalc_1")
      assert_received {:page, %{"limit" => "100"}}
    end

    test "a page that fails is an error, never part of the list" do
      stub_line_pages(10)
      assert {:error, {:stripe, "http_500", _}} = Stripe.tax_line_items("taxcalc_1", page_size: 10)
    end

    test "the request's tax_behavior (the country setting) is sent for every line and the shipping" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:form, URI.decode_query(body)})
        Req.Test.json(conn, %{"id" => "taxcalc_1", "tax_amount_exclusive" => 0})
      end)

      request = %{lines: [%{ref: "item-0", amount_cents: 913, tax_code: nil}], shipping: %{amount_cents: 500, tax_code: nil},
                  address: @address, tax_behavior: "exclusive"}

      assert {:ok, _} = Stripe.calculate_tax(request)
      assert_received {:form, form}
      assert form["line_items[0][tax_behavior]"] == "exclusive"
      assert form["shipping_cost[tax_behavior]"] == "exclusive"
    end

    test "recording a calculation: its id and the order number, with the idempotency key" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:req, conn.request_path, URI.decode_query(body), Plug.Conn.get_req_header(conn, "idempotency-key")})
        Req.Test.json(conn, %{"id" => "tax_1", "type" => "transaction"})
      end)

      assert Stripe.record_tax("taxcalc_1", "UDO-ABC123", "taxtx:o1") == {:ok, %{id: "tax_1"}}
      assert_received {:req, "/v1/tax/transactions/create_from_calculation", form, ["taxtx:o1"]}
      assert form == %{"calculation" => "taxcalc_1", "reference" => "UDO-ABC123"}
    end

    test "a reversal is always partial, with a negative flat amount (tax included), never mode=full" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:req, conn.request_path, URI.decode_query(body), Plug.Conn.get_req_header(conn, "idempotency-key")})
        Req.Test.json(conn, %{"id" => "tax_rev_1", "type" => "reversal"})
      end)

      assert Stripe.reverse_tax("tax_1", "UDO-ABC123-refund-re_1", 816, "UDO-ABC123-refund-re_1") == {:ok, %{id: "tax_rev_1"}}
      assert_received {:req, "/v1/tax/transactions/create_reversal", form, ["UDO-ABC123-refund-re_1"]}
      assert form == %{"mode" => "partial", "original_transaction" => "tax_1", "reference" => "UDO-ABC123-refund-re_1", "flat_amount" => "-816"}
    end

    test "a payment's refunds are read over every page" do
      test_pid = self()

      Req.Test.stub(Stripe, fn conn ->
        params = URI.decode_query(conn.query_string)
        send(test_pid, {:page, params})

        case params["starting_after"] do
          nil -> Req.Test.json(conn, %{"has_more" => true, "data" => [%{"id" => "re_1", "amount" => 500, "status" => "succeeded", "created" => 1}]})
          "re_1" -> Req.Test.json(conn, %{"has_more" => false, "data" => [%{"id" => "re_2", "amount" => 200, "status" => "pending", "created" => 2,
                                                                          "metadata" => %{"udo_tip_only" => "true"}}]})
        end
      end)

      assert {:ok, [%{id: "re_1", amount: 500, status: "succeeded", metadata: %{}}, %{id: "re_2", metadata: %{"udo_tip_only" => "true"}}]} =
               Stripe.list_refunds("pi_1")

      assert_received {:page, %{"payment_intent" => "pi_1", "limit" => "100"}}
      assert_received {:page, %{"starting_after" => "re_1"}}
    end
  end
end
