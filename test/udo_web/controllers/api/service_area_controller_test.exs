defmodule UdoWeb.Api.ServiceAreaControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.ZoneFixtures
  import Mox

  alias Udo.Accounts
  alias Udo.Brands.Brand
  alias Udo.Repo

  setup %{conn: conn} do
    stub_google()
    user = user!()
    token = Accounts.generate_user_session_token(user)
    {:ok, conn: put_req_header(conn, "authorization", "Bearer " <> token), user: user}
  end

  describe "POST /api/v1/addresses" do
    setup do
      dc_polygon!()
      :ok
    end

    test "Baltimore street with DC coordinates is rejected with the city", %{conn: conn} do
      {lat, lng} = white_house()

      body =
        conn
        |> post("/api/v1/addresses", %{
          "street" => "2325 Hollins Ferry Rd",
          "cityStateZip" => "Baltimore, MD 21230",
          "addressType" => "house",
          "latitude" => lat,
          "longitude" => lng
        })
        |> json_response(422)

      assert body["error"] == "out_of_zone"
      assert body["city"] == "Baltimore"
      assert body["message"] == "We're not in Baltimore yet"
    end

    test "a DC street is saved with coordinates", %{conn: conn} do
      body =
        conn
        |> post("/api/v1/addresses", %{
          "street" => "1600 Pennsylvania Ave NW",
          "cityStateZip" => "Washington, DC 20500",
          "addressType" => "house"
        })
        |> json_response(201)

      assert body["latitude"] == elem(white_house(), 0)
    end

    test "an unverifiable address is a JSON 422, not a 500", %{conn: conn} do
      body =
        conn
        |> post("/api/v1/addresses", %{"street" => "123 Main St", "addressType" => "house"})
        |> json_response(422)

      assert body["error"] == "geocode_failed"
    end
  end

  describe "paused (no active polygons)" do
    test "address saves get service_paused", %{conn: conn} do
      body =
        conn
        |> post("/api/v1/addresses", %{
          "street" => "1600 Pennsylvania Ave NW",
          "cityStateZip" => "Washington, DC 20500",
          "addressType" => "house"
        })
        |> json_response(422)

      assert body["error"] == "service_paused"
      assert body["message"] =~ "We're not taking orders right now"
    end

    test "the brand feed shows no brands when filtering by polygons", %{conn: _conn} do
      %Brand{}
      |> Brand.changeset(%{
        id: Brand.new_id(),
        name: "Open Late",
        brand_type: "restaurant",
        is_active: true
      })
      |> Repo.insert!()

      assert Udo.Brands.list_public_brands(%{"filterByActivePolygons" => "true"}) == []
    end
  end

  describe "POST /api/v1/orders/check-address" do
    setup do
      dc_polygon!()
      :ok
    end

    test "out-of-zone default address is a 422 with no side effects", %{conn: conn, user: user} do
      legacy_address!(user, "2325 Hollins Ferry Rd, Baltimore, MD 21230")

      body = conn |> post("/api/v1/orders/check-address", %{}) |> json_response(422)

      assert body["error"] == "out_of_zone"
      assert body["city"] == "Baltimore"
      assert Repo.aggregate(Udo.Orders.Order, :count) == 0
    end

    test "in-zone default address is ok", %{conn: conn, user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

      assert %{"ok" => true, "addressId" => id} =
               conn |> post("/api/v1/orders/check-address", %{}) |> json_response(200)

      assert id == address.id
    end
  end

  test "POST /api/v1/check-zone is public and keeps the Go shape" do
    dc_polygon!()
    {lat, lng} = white_house()
    {b_lat, b_lng} = baltimore()

    # No Authorization header: old app builds call it without a token
    assert %{"insideZone" => true} =
             build_conn()
             |> post("/api/v1/check-zone", %{latitude: lat, longitude: lng})
             |> json_response(200)

    assert %{"insideZone" => false} =
             build_conn()
             |> post("/api/v1/check-zone", %{latitude: b_lat, longitude: b_lng})
             |> json_response(200)
  end

  describe "POST /api/v1/addresses/check" do
    setup do
      dc_polygon!()
      :ok
    end

    test "in zone", %{conn: conn} do
      assert %{"inZone" => true} =
               conn
               |> post("/api/v1/addresses/check", %{
                 "street" => "1600 Pennsylvania Ave NW",
                 "cityStateZip" => "Washington, DC 20500"
               })
               |> json_response(200)
    end

    test "out of zone returns everything the waitlist screen needs", %{conn: conn} do
      user = Repo.update!(Ecto.Changeset.change(user!(), email: "jay@example.com"))
      token = Accounts.generate_user_session_token(user)

      body =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> token)
        |> post("/api/v1/addresses/check", %{
          "street" => "2325 Hollins Ferry Rd",
          "cityStateZip" => "Baltimore, MD 21230"
        })
        |> json_response(200)

      assert %{
               "inZone" => false,
               "reason" => "out_of_zone",
               "city" => "Baltimore",
               "zip" => "21230",
               "heading" => "We're not in Baltimore yet",
               "contact" => "jay@example.com",
               "alreadyOnList" => false
             } = body

      assert body["detail"] =~ "We're starting in Washington, DC"
      assert body["address"] == "2325 Hollins Ferry Rd, Baltimore, MD 21230"
    end

    test "a saved address is checked by id", %{conn: conn, user: user} do
      address = legacy_address!(user, "2325 Hollins Ferry Rd, Baltimore, MD 21230")

      assert %{"inZone" => false, "city" => "Baltimore"} =
               conn
               |> post("/api/v1/addresses/check", %{"addressId" => address.id})
               |> json_response(200)

      assert conn
             |> post("/api/v1/addresses/check", %{"addressId" => Ecto.UUID.generate()})
             |> json_response(404)
    end

    test "current location by coordinates", %{conn: conn} do
      {lat, lng} = baltimore()

      assert %{"inZone" => false, "reason" => "out_of_zone"} =
               conn
               |> post("/api/v1/addresses/check", %{latitude: lat, longitude: lng})
               |> json_response(200)
    end

    test "paused and unverifiable", %{conn: conn} do
      assert %{"inZone" => false, "reason" => "geocode_failed"} =
               conn
               |> post("/api/v1/addresses/check", %{"street" => "123 Main St"})
               |> json_response(200)

      Repo.delete_all(Udo.Metadata)

      assert %{"inZone" => false, "reason" => "paused", "heading" => "We're paused for now"} =
               conn
               |> post("/api/v1/addresses/check", %{
                 "street" => "1600 Pennsylvania Ave NW",
                 "cityStateZip" => "Washington, DC 20500"
               })
               |> json_response(200)
    end
  end

  describe "POST /api/v1/zone-interest" do
    test "joins, then reports already on the list", %{conn: conn} do
      {lat, lng} = baltimore()

      params = %{
        "contact" => "jay@example.com",
        "address" => "2325 Hollins Ferry Rd, Baltimore, MD 21230",
        "city" => "Baltimore",
        "zipCode" => "21230",
        "latitude" => lat,
        "longitude" => lng
      }

      assert %{"status" => "joined"} =
               conn |> post("/api/v1/zone-interest", params) |> json_response(201)

      assert %{"status" => "already", "alreadyExists" => true, "message" => message} =
               conn |> post("/api/v1/zone-interest", params) |> json_response(200)

      assert message =~ "already on the list for Baltimore"
      assert Repo.aggregate(Udo.ZoneInterest, :count) == 1
    end

    test "legacy {email, phone, zipCode} body still works", %{conn: conn} do
      assert conn
             |> post("/api/v1/zone-interest", %{
               "email" => "",
               "phone" => "202-555-0143",
               "zipCode" => "21230"
             })
             |> json_response(201)

      assert Repo.one!(Udo.ZoneInterest).phone == "2025550143"
    end

    test "bad contact is a 422", %{conn: conn} do
      assert %{"error" => "invalid_contact"} =
               conn
               |> post("/api/v1/zone-interest", %{"contact" => "jay@", "city" => "Baltimore"})
               |> json_response(422)
    end

    test "requires a token" do
      assert build_conn() |> post("/api/v1/zone-interest", %{}) |> json_response(401)
    end
  end

  describe "POST /api/v1/orders (iOS checkout payload)" do
    setup do
      dc_polygon!()
      :ok
    end

    defp ios_order(address_id) do
      %{
        "restaurantId" => "brand-1",
        "restaurantName" => "Pizza Place",
        "items" => [
          %{
            "itemId" => "i1",
            "itemName" => "Margherita",
            "price" => 12.5,
            "quantity" => 2,
            "selectedOptions" => ["Large"],
            "specialInstructions" => "extra basil",
            "imageURL" => ""
          }
        ],
        "subtotal" => 25.0,
        "deliveryFee" => 5.0,
        "serviceFee" => 1.5,
        "tax" => 2.0,
        "tip" => 3.0,
        "total" => 36.5,
        "deliveryAddress" => %{
          "street" => "1600 Pennsylvania Ave NW",
          "cityStateZip" => "Washington, DC 20500"
        },
        "addressId" => address_id,
        "leaveAtDoor" => true,
        "paymentIntentId" => "pi_held"
      }
    end

    # Server price: 2 × 12.50 + Stripe's tax (2.00, as the hold carries it) + 5.00 + 1.50 + 3.00 = 36.50;
    # hold = ⌈36.50 × 1.15⌉ = 4198¢
    defp held_card(user) do
      %{id: "pi_held", status: "requires_capture", amount: 4198, amount_received: 0, client_secret: nil,
        created: 0, metadata: Map.merge(Udo.DataCase.held_tax_meta(200), %{"app" => "udo", "user_id" => user.id})}
    end

    test "creates the order and returns top-level id and orderNumber", %{conn: conn, user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      expect(Udo.PaymentsMock, :retrieve_intent, fn "pi_held" -> {:ok, held_card(user)} end)

      body = conn |> post("/api/v1/orders", ios_order(address.id)) |> json_response(201)

      assert "PIZZAPLACE-" <> _ = body["orderNumber"]
      order = Repo.get!(Udo.Orders.Order, body["id"])
      assert order.brand_name == "Pizza Place"
      assert order.item_count == 2
      assert order.payment_status == "authorized"
      assert order.payment_intent_id == "pi_held"
      assert order.authorized_cents == 4198
      assert order.total_amount == Decimal.new("36.50")
      assert order.delivery_notes == "Leave at door"

      assert [%{"name" => "Margherita", "qty" => 2, "note" => "extra basil"}] =
               order.items_snapshot

      assert order.delivery_address["address_id"] == address.id

      # Listing and fetching
      assert %{"data" => [_]} = conn |> get("/api/v1/orders") |> json_response(200)
      assert %{"id" => _} = conn |> get("/api/v1/orders/#{order.id}") |> json_response(200)
      assert conn |> get("/api/v1/orders/competitor-estimate") |> json_response(404)

      # A double-tap with the same payment returns the same order (no second retrieve).
      assert %{"id" => same} = conn |> post("/api/v1/orders", ios_order(address.id)) |> json_response(201)
      assert same == order.id
      assert Repo.aggregate(Udo.Orders.Order, :count) == 1
    end

    test "no payment, no order", %{conn: conn, user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      params = Map.delete(ios_order(address.id), "paymentIntentId")

      assert %{"error" => "payment_required"} = conn |> post("/api/v1/orders", params) |> json_response(402)
      assert Repo.aggregate(Udo.Orders.Order, :count) == 0
    end

    test "out-of-zone address is a 422 and no order is created", %{conn: conn, user: user} do
      address = legacy_address!(user, "2325 Hollins Ferry Rd, Baltimore, MD 21230")
      # Refused after the card was held → the hold is released right away (the hold is read
      # first for its tax, then again by the release).
      expect(Udo.PaymentsMock, :retrieve_intent, 2, fn "pi_held" -> {:ok, held_card(user)} end)
      expect(Udo.PaymentsMock, :cancel_intent, fn "pi_held", "cancel:pi:pi_held" -> {:ok, %{held_card(user) | status: "canceled"}} end)

      body = conn |> post("/api/v1/orders", ios_order(address.id)) |> json_response(422)

      assert body["error"] == "out_of_zone"
      assert body["city"] == "Baltimore"
      assert Repo.aggregate(Udo.Orders.Order, :count) == 0
    end
  end
end
