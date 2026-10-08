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
end
