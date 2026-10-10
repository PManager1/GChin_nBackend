defmodule Udo.GeocodingKeyTest do
  # Not async: changes the global :google_maps_api_key config.
  use ExUnit.Case, async: false

  import Udo.ZoneFixtures

  alias Udo.Geocoding

  test "fails closed without an API key, without calling Google" do
    stub_google()
    Application.put_env(:udo, :google_maps_api_key, nil)
    on_exit(fn -> Application.put_env(:udo, :google_maps_api_key, "test-key") end)

    assert Geocoding.geocode_text("1600 Pennsylvania Ave, Washington, DC") ==
             {:error, :geocode_failed}

    assert Geocoding.place_details("dc", nil) == {:error, :geocode_failed}
    assert Geocoding.autocomplete("1600 Penn", nil) == []
    assert Geocoding.road_miles({38.9, -77.03}, white_house()) == {:error, :missing_api_key}
    refute_received {:google_called, _, _}
  end

  describe "road_miles/3 (Routes API)" do
    test "driving meters become miles; the route line only when asked" do
      stub_google()
      from = {38.9, -77.03}

      assert {:ok, %{miles: miles, polyline: nil}} = Geocoding.road_miles(from, white_house())
      assert miles == road_miles(from, white_house())
      assert_received {:google_called, "routes", %{"travelMode" => "DRIVE", "routingPreference" => "TRAFFIC_UNAWARE", "fieldmask" => "routes.distanceMeters"}}

      assert {:ok, %{polyline: line}} = Geocoding.road_miles(from, white_house(), polyline: true)
      assert is_binary(line)
      assert_received {:google_called, "routes", %{"fieldmask" => "routes.distanceMeters,routes.polyline.encodedPolyline"}}
    end

    test "the key goes in a header, never in the URL" do
      Req.Test.stub(Udo.Geocoding, fn conn ->
        assert Plug.Conn.get_req_header(conn, "x-goog-api-key") == ["test-key"]
        assert conn.query_string == ""
        Req.Test.json(conn, %{"routes" => [%{"distanceMeters" => 1609}]})
      end)

      assert {:ok, %{miles: miles}} = Geocoding.road_miles({38.9, -77.03}, white_house())
      assert_in_delta miles, 1.0, 0.001
    end

    test "no route, or Google down, is an error (callers fall back)" do
      stub_google(%{"routes" => fn _ -> %{} end})
      assert Geocoding.road_miles({38.9, -77.03}, white_house()) == {:error, :no_route}

      stub_google(%{"routes" => fn _ -> :timeout end})
      assert {:error, _} = Geocoding.road_miles({38.9, -77.03}, white_house())
    end
  end
end
