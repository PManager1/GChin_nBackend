defmodule Udo.ServiceAreaTest do
  use Udo.DataCase, async: true

  import Udo.ZoneFixtures

  alias Udo.{Geocoding, Geofencing, ZoneInterests}

  describe "Geofencing.check_location/2" do
    test "a real DC point is inside and Baltimore is outside (lat/lng order)" do
      dc_polygon!()
      {dc_lat, dc_lng} = white_house()
      {b_lat, b_lng} = baltimore()

      assert Geofencing.check_location(dc_lat, dc_lng) == :ok
      assert Geofencing.check_location(b_lat, b_lng) == {:error, :out_of_zone}
      # Swapped coordinates must not pass
      assert Geofencing.check_location(dc_lng, dc_lat) == {:error, :out_of_zone}
    end

    test "no active polygons means paused: nowhere is served" do
      {lat, lng} = white_house()
      assert Geofencing.check_location(lat, lng) == {:error, :paused}
      assert Geofencing.service_status() == :paused

      polygon = dc_polygon!()
      {:ok, _} = Geofencing.update_polygon(polygon.id, %{"active" => false})
      assert Geofencing.check_location(lat, lng) == {:error, :paused}
      refute Geofencing.in_service_area?(lat, lng)
    end

    test "missing coordinates are out of zone" do
      dc_polygon!()
      assert Geofencing.check_location(nil, nil) == {:error, :out_of_zone}
    end
  end

  describe "Geocoding" do
    test "geocode_text parses city, zip and coordinates" do
      stub_google()

      assert {:ok, %{city: "Baltimore", zip: "21230", lat: 39.2847, lng: -76.6205}} =
               Geocoding.geocode_text("2325 Hollins Ferry Rd, Baltimore, MD")
    end

    test "geocode_text rejects loose matches" do
      for opts <- [
            [partial_match: true],
            [location_type: "APPROXIMATE"],
            [location_type: "GEOMETRIC_CENTER", types: ["route"]],
            [types: ["locality", "political"]]
          ] do
        stub_google(%{
          "geocode" => fn _ -> geocode_body(white_house(), "Washington", "20500", opts) end
        })

        assert Geocoding.geocode_text("1600 Pennsylvania Ave, Washington, DC") ==
                 {:error, :geocode_failed}
      end
    end

    test "geocode_text fails closed on errors and blank input" do
      stub_google(%{"geocode" => fn _ -> :timeout end})

      assert Geocoding.geocode_text("1600 Pennsylvania Ave, Washington, DC") ==
               {:error, :geocode_failed}

      stub_google(%{"geocode" => fn _ -> %{"status" => "OVER_QUERY_LIMIT"} end})

      assert Geocoding.geocode_text("1600 Pennsylvania Ave, Washington, DC") ==
               {:error, :geocode_failed}

      assert Geocoding.geocode_text("  ") == {:error, :geocode_failed}
      assert Geocoding.geocode_text(nil) == {:error, :geocode_failed}
    end

    test "city falls back to sublocality" do
      stub_google(%{
        "details" => fn _ ->
          %{
            "status" => "OK",
            "result" => %{
              "geometry" => %{"location" => %{"lat" => 40.68, "lng" => -73.94}},
              "address_components" => [
                %{
                  "long_name" => "Brooklyn",
                  "types" => ["sublocality_level_1", "sublocality", "political"]
                },
                %{"long_name" => "11216", "types" => ["postal_code"]}
              ]
            }
          }
        end
      })

      assert {:ok, %{city: "Brooklyn", zip: "11216"}} =
               Geocoding.place_details("brooklyn", "session-1")
    end

    test "autocomplete and details share the session token" do
      stub_google()

      assert [%{place_id: "dc"} | _] = Geocoding.autocomplete("1600 Penn", "tok-123")
      assert_received {:google_called, "autocomplete", %{"sessiontoken" => "tok-123"}}

      assert {:ok, _} = Geocoding.place_details("dc", "tok-123")
      assert_received {:google_called, "details", %{"sessiontoken" => "tok-123"}}
    end

    test "autocomplete returns [] on failure" do
      stub_google(%{"autocomplete" => fn _ -> :timeout end})
      assert Geocoding.autocomplete("1600 Penn", nil) == []
    end
  end

  describe "ZoneInterests" do
    setup do
      {:ok, user: user!()}
    end

    defp baltimore_attrs(overrides \\ %{}) do
      {lat, lng} = baltimore()

      Map.merge(
        %{
          contact: "jay@example.com",
          address: "2325 Hollins Ferry Rd, Baltimore, MD",
          city: "Baltimore",
          zip_code: "21230",
          latitude: lat,
          longitude: lng
        },
        overrides
      )
    end

    test "joins once per area; a repeat is :already with no duplicate row", %{user: user} do
      assert ZoneInterests.join(user.id, baltimore_attrs()) == {:ok, :joined}

      assert ZoneInterests.join(user.id, baltimore_attrs(%{city: "BALTIMORE "})) ==
               {:ok, :already}

      assert Repo.aggregate(Udo.ZoneInterest, :count) == 1

      assert ZoneInterests.on_list?(user.id, %{city: "Baltimore"})
      refute ZoneInterests.on_list?(user.id, %{city: "Philadelphia"})
    end

    test "a null city falls back to zip and still dedupes", %{user: user} do
      attrs = baltimore_attrs(%{city: nil})
      assert ZoneInterests.join(user.id, attrs) == {:ok, :joined}
      assert ZoneInterests.join(user.id, attrs) == {:ok, :already}
      assert Repo.aggregate(Udo.ZoneInterest, :count) == 1
      assert Repo.one!(Udo.ZoneInterest).area_key == "zip:21230"
    end

    test "no city or zip falls back to rounded coordinates", %{user: user} do
      attrs = baltimore_attrs(%{city: nil, zip_code: nil})
      assert ZoneInterests.join(user.id, attrs) == {:ok, :joined}
      assert ZoneInterests.join(user.id, attrs) == {:ok, :already}
      assert Repo.one!(Udo.ZoneInterest).area_key == "pt:39.28,-76.62"
    end

    test "stores email or phone from one contact field", %{user: user} do
      assert {:ok, :joined} =
               ZoneInterests.join(user.id, baltimore_attrs(%{contact: " Jay@Example.com "}))

      assert %{email: "jay@example.com", phone: nil} = Repo.one!(Udo.ZoneInterest)

      assert {:ok, :joined} =
               ZoneInterests.join(
                 user.id,
                 baltimore_attrs(%{city: "Towson", contact: "(202) 555-0143"})
               )

      assert Repo.get_by!(Udo.ZoneInterest, city: "Towson").phone == "2025550143"
    end

    test "rejects an invalid contact", %{user: user} do
      assert {:error, changeset} =
               ZoneInterests.join(user.id, baltimore_attrs(%{contact: "jay@"}))

      assert %{contact: [_]} = errors_on(changeset)
      refute Udo.ZoneInterest.valid_contact?("12345")
    end
  end
end
