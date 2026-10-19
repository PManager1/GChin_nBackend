defmodule Udo.AddressZoneTest do
  use Udo.DataCase, async: true

  import Udo.ZoneFixtures

  alias Udo.{Addresses, Orders}

  setup do
    dc_polygon!()
    stub_google()
    {:ok, user: user!()}
  end

  defp order_attrs(extra \\ %{}) do
    Map.merge(
      %{
        "brand_id" => "store",
        "brand_name" => "Store",
        "subtotal" => 10.0,
        "delivery_fee" => 2.99,
        "service_fee" => 1.5,
        "tax" => 0.8,
        "tip" => 1.5,
        "total_amount" => 16.79,
        "item_count" => 1,
        "items_snapshot" => [%{"name" => "Item", "price" => 10.0, "qty" => 1}],
        "delivery_address" => %{"street" => "anything"}
      },
      extra
    )
  end

  describe "create_address/3" do
    test "API path ignores client coordinates: DC coords + Baltimore text is rejected", %{
      user: user
    } do
      {lat, lng} = white_house()

      attrs = %{
        "display" => "2325 Hollins Ferry Rd, Baltimore, MD",
        "address_type" => "house",
        "latitude" => lat,
        "longitude" => lng
      }

      assert {:error, {:out_of_zone, %{city: "Baltimore"}}} =
               Addresses.create_address(user.id, attrs)

      assert Addresses.list_user_addresses(user.id) == []
    end

    test "an in-zone address is saved with server-resolved coordinates", %{user: user} do
      attrs = %{
        "display" => "1600 Pennsylvania Ave NW, Washington, DC",
        "address_type" => "house",
        "latitude" => 0.0,
        "longitude" => 0.0
      }

      assert {:ok, address} = Addresses.create_address(user.id, attrs)
      assert {address.latitude, address.longitude} == white_house()
    end

    test "trusted coordinates (our own place_details) skip geocoding", %{user: user} do
      {lat, lng} = white_house()

      attrs = %{
        "display" => "1600 Pennsylvania Ave NW",
        "address_type" => "house",
        "latitude" => lat,
        "longitude" => lng
      }

      assert {:ok, _address} = Addresses.create_address(user.id, attrs, trusted_coords: true)
      refute_received {:google_called, _, _}
    end

    test "a place_id is resolved on the server", %{user: user} do
      attrs = %{"display" => "somewhere", "place_id" => "baltimore", "address_type" => "house"}

      assert {:error, {:out_of_zone, %{city: "Baltimore"}}} =
               Addresses.create_address(user.id, attrs)
    end

    test "fails closed when the address can't be geocoded", %{user: user} do
      stub_google(%{"geocode" => fn _ -> :timeout end})

      attrs = %{
        "display" => "1600 Pennsylvania Ave NW, Washington, DC",
        "address_type" => "house"
      }

      assert Addresses.create_address(user.id, attrs) == {:error, :geocode_failed}
    end

    test "update_address re-checks a changed display", %{user: user} do
      {:ok, address} =
        Addresses.create_address(user.id, %{
          "display" => "1600 Pennsylvania Ave NW, Washington, DC",
          "address_type" => "house"
        })

      assert {:error, {:out_of_zone, _}} =
               Addresses.update_address(user.id, address.id, %{
                 "display" => "2325 Hollins Ferry Rd, Baltimore, MD"
               })

      # Other fields can change without a new lookup, and client coordinates are ignored
      assert {:ok, updated} =
               Addresses.update_address(user.id, address.id, %{
                 "gate_code" => "1234",
                 "latitude" => 1.0
               })

      assert updated.gate_code == "1234"
      assert updated.latitude == address.latitude
    end
  end

  describe "ZIP for tax" do
    test "Google's suggestion text gets the place's ZIP when saved (API and web modal)", %{user: user} do
      attrs = %{"display" => "1600 Pennsylvania Ave NW, Washington, DC, USA", "address_type" => "house"}
      assert {:ok, address} = Addresses.create_address(user.id, attrs)
      assert address.display == "1600 Pennsylvania Ave NW, Washington, DC 20500, USA"

      {lat, lng} = white_house()
      web = Map.merge(attrs, %{"latitude" => lat, "longitude" => lng, "zip" => "20500"})
      assert {:ok, address} = Addresses.create_address(user.id, web, trusted_coords: true)
      assert address.display == "1600 Pennsylvania Ave NW, Washington, DC 20500, USA"
    end

    test "an old saved address without a ZIP gets it once, then Google isn't asked again", %{user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC, USA")

      fixed = Addresses.add_missing_zip(address)
      assert fixed.display == "1600 Pennsylvania Ave NW, Washington, DC 20500, USA"
      assert Repo.reload!(address).display == fixed.display
      assert_received {:google_called, "geocode", _}

      Addresses.add_missing_zip(fixed)
      refute_received {:google_called, _, _}
    end

    test "text with no state, or a lookup that fails, stays as it is", %{user: user} do
      assert Addresses.with_zip("1600 Pennsylvania Ave NW", "20500") == "1600 Pennsylvania Ave NW"
      assert Addresses.with_zip("5 Main St, Silver Spring, MD", nil) == "5 Main St, Silver Spring, MD"

      address = legacy_address!(user, "1 Nowhere Rd, Springfield, ZZ")
      assert Addresses.add_missing_zip(address).display == "1 Nowhere Rd, Springfield, ZZ"
    end
  end

  describe "legacy addresses without coordinates" do
    test "ensure_coordinates geocodes and saves them", %{user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

      assert {:ok, updated} = Addresses.ensure_coordinates(address)
      assert {updated.latitude, updated.longitude} == white_house()
      assert Repo.get!(Udo.Address, address.id).latitude == updated.latitude

      # Already has coordinates: no second lookup
      assert_received {:google_called, "geocode", _}
      assert {:ok, _} = Addresses.ensure_coordinates(updated)
      refute_received {:google_called, "geocode", _}
    end

    test "check_saved_address reports out of zone with the city", %{user: user} do
      address = legacy_address!(user, "2325 Hollins Ferry Rd, Baltimore, MD 21230")

      assert {:error, {:out_of_zone, %{city: "Baltimore"}}} =
               Addresses.check_saved_address(address)
    end

    test "backfill updates rows that geocode and leaves the rest", %{user: user} do
      legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      legacy_address!(user, "Nowhere that exists", false)

      assert %{updated: 1, failed: 1} =
               ExUnit.CaptureIO.with_io(fn -> Addresses.backfill_coordinates(sleep_ms: 0) end)
               |> elem(0)
    end
  end

  describe "Orders.create_order/3" do
    test "an out-of-zone address is rejected before payment, and nothing is inserted", %{
      user: user
    } do
      legacy_address!(user, "2325 Hollins Ferry Rd, Baltimore, MD 21230")
      test_pid = self()

      authorize = fn _user, _attrs ->
        send(test_pid, :payment_called)
        :ok
      end

      assert {:error, {:out_of_zone, %{city: "Baltimore"}}} =
               Orders.create_order(user, order_attrs(), authorize_payment: authorize)

      refute_received :payment_called
      assert Repo.aggregate(Udo.Orders.Order, :count) == 0
    end

    test "paused service blocks orders before payment", %{user: user} do
      Repo.delete_all(Udo.Metadata)
      legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      test_pid = self()

      authorize = fn _user, _attrs ->
        send(test_pid, :payment_called)
        :ok
      end

      assert Orders.create_order(user, order_attrs(), authorize_payment: authorize) ==
               {:error, :paused}

      refute_received :payment_called
    end

    test "an in-zone default address places the order with server coordinates", %{user: user} do
      address = legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")
      test_pid = self()

      authorize = fn _user, _attrs ->
        send(test_pid, :payment_called)
        :ok
      end

      attrs =
        order_attrs(%{
          "delivery_address" => %{
            "street" => address.display,
            "latitude" => 39.0,
            "longitude" => -76.0
          }
        })

      assert {:ok, order} = Orders.create_order(user, attrs, authorize_payment: authorize)

      assert_received :payment_called
      assert order.delivery_address["latitude"] == elem(white_house(), 0)
      assert order.delivery_address["address_id"] == address.id
    end

    test "old builds with no saved address: a bare street is not enough", %{user: user} do
      assert Orders.create_order(
               user,
               order_attrs(%{"delivery_address" => %{"street" => "1600 Pennsylvania Ave NW"}})
             ) ==
               {:error, :geocode_failed}

      refute_received {:google_called, _, _}

      full = %{"street" => "1600 Pennsylvania Ave NW", "cityStateZip" => "Washington, DC 20500"}
      assert {:ok, _order} = Orders.create_order(user, order_attrs(%{"delivery_address" => full}))
    end
  end
end
