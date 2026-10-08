defmodule UdoWeb.Api.PaymentControllerTest do
  use UdoWeb.ConnCase, async: true

  import Mox
  import Udo.ChatFixtures, only: [user!: 0]

  setup :verify_on_exit!

  @body %{
    "restaurantId" => "brand-1",
    "restaurantName" => "Store",
    "deliveryFee" => 2.0,
    "serviceFee" => 1.0,
    "tip" => 0,
    "items" => [%{"itemId" => "p1", "itemName" => "Milk", "price" => 3.49, "quantity" => 2}]
  }

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  defp held(cents), do: {:ok, %{id: "pi_app", status: "requires_payment_method", amount: cents, amount_received: 0,
                                client_secret: "pi_app_secret", created: 0, metadata: %{}}}

  test "the Idempotency-Key header reaches the processor, scoped to the caller", %{conn: conn} do
    user = user!()
    key = "intent:#{user.id}:3f1c2b9e-retry"
    expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [idempotency_key: ^key] -> held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn
             |> authed(user)
             |> put_req_header("idempotency-key", "3f1c2b9e-retry")
             |> post(~p"/api/v1/payments/intents", @body)
             |> json_response(200)
  end

  test "old builds without the header work as before", %{conn: conn} do
    expect(Udo.PaymentsMock, :create_intent, fn cents, _meta, [] -> held(cents) end)

    assert %{"paymentIntentId" => "pi_app"} =
             conn |> authed(user!()) |> post(~p"/api/v1/payments/intents", @body) |> json_response(200)
  end
end
