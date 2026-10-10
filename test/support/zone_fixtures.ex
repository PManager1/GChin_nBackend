defmodule Udo.ZoneFixtures do
  @moduledoc """
  Test helpers for the service-area check: a DC polygon and a stubbed Google
  (Places / Geocoding via Req.Test, see `config :udo, :geocoding_req_options`).
  """
  alias Udo.Accounts.User
  alias Udo.{Address, Geofencing, Repo}

  # Real points, so a lat/lng swap anywhere would fail the tests.
  @white_house {38.8977, -77.0365}
  @baltimore {39.2847, -76.6205}
  # The stubbed Routes API: road miles = straight line × this.
  @road_factor 1.25

  def white_house, do: @white_house
  def baltimore, do: @baltimore

  @doc "An active rectangle around Washington, DC."
  def dc_polygon!(attrs \\ %{}) do
    {:ok, polygon} =
      Geofencing.create_polygon(
        Map.merge(
          %{
            "name" => "DC",
            "color" => "#f59e0b",
            "coordinates" => [
              %{"lat" => 38.79, "lng" => -77.12},
              %{"lat" => 38.99, "lng" => -77.12},
              %{"lat" => 38.99, "lng" => -76.91},
              %{"lat" => 38.79, "lng" => -76.91}
            ]
          },
          attrs
        )
      )

    polygon
  end

  def user!(attrs \\ %{}) do
    Repo.insert!(
      struct(
        %User{id: Ecto.UUID.generate(), phone: "+1555#{System.unique_integer([:positive])}"},
        attrs
      )
    )
  end

  @doc "A saved address as rows looked before the zone check: no coordinates."
  def legacy_address!(user, display, is_default \\ true) do
    Repo.insert!(%Address{
      user_id: user.id,
      display: display,
      address_type: "house",
      is_default: is_default
    })
  end

  @doc """
  Stubs Google. Text containing "Washington" or "Pennsylvania" geocodes to the
  White House, "Baltimore" or "Hollins Ferry" to Baltimore; anything else has no
  results. Routes ("routes", `Udo.Geocoding.road_miles/3`) answer the straight
  line × #{@road_factor} (`road_miles/2` here), with a fake route line when asked.
  `overrides` maps a path ("geocode", "details", "autocomplete", "routes") to a
  `fn params -> body end` (return `:timeout` to simulate a transport error).
  """
  def stub_google(overrides \\ %{}) do
    Req.Test.stub(Udo.Geocoding, fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)

      kind =
        cond do
          String.ends_with?(conn.request_path, "/geocode/json") -> "geocode"
          String.ends_with?(conn.request_path, "/details/json") -> "details"
          String.ends_with?(conn.request_path, "/autocomplete/json") -> "autocomplete"
          String.ends_with?(conn.request_path, ":computeRoutes") -> "routes"
        end

      params =
        if kind == "routes" do
          {:ok, raw, _conn} = Plug.Conn.read_body(conn)
          raw |> Jason.decode!() |> Map.put("fieldmask", conn |> Plug.Conn.get_req_header("x-goog-fieldmask") |> List.first())
        else
          conn.query_params
        end

      send(self_pid(), {:google_called, kind, params})

      body =
        case Map.fetch(overrides, kind) do
          {:ok, fun} -> fun.(params)
          :error -> default_body(kind, params)
        end

      case body do
        :timeout -> Req.Test.transport_error(conn, :timeout)
        body -> Req.Test.json(conn, body)
      end
    end)

    Process.put(:zone_fixtures_test_pid, self())
    :ok
  end

  # The stub runs in whichever process calls Google (the test, a LiveView, a task).
  # Messages always go to the test: the caller's own pid, else the first process in
  # its $callers chain (LiveViews and tasks started by the test have it).
  defp self_pid, do: Process.get(:zone_fixtures_test_pid) || List.last(Process.get(:"$callers", [])) || self()

  defp default_body("geocode", %{"address" => address}), do: geocode_for(address)

  defp default_body("routes", %{"origin" => from, "destination" => to, "fieldmask" => mask}) do
    route = %{"distanceMeters" => road_meters(point(from), point(to))}
    route = if mask =~ "polyline", do: Map.put(route, "polyline", %{"encodedPolyline" => "_p~iF~ps|U_ulLnnqC"}), else: route
    %{"routes" => [route]}
  end

  defp default_body("details", %{"place_id" => "dc"}),
    do: details_body(@white_house, "Washington", "20500")

  defp default_body("details", %{"place_id" => "baltimore"}),
    do: details_body(@baltimore, "Baltimore", "21230")

  defp default_body("details", _), do: %{"status" => "NOT_FOUND"}

  defp default_body("autocomplete", _),
    do: %{
      "status" => "OK",
      "predictions" => [
        %{"description" => "1600 Pennsylvania Ave NW, Washington, DC", "place_id" => "dc"},
        %{"description" => "2325 Hollins Ferry Rd, Baltimore, MD", "place_id" => "baltimore"}
      ]
    }

  defp point(%{"location" => %{"latLng" => %{"latitude" => lat, "longitude" => lng}}}), do: {lat, lng}

  @doc "The miles the server reads from the stubbed Routes API between two `{lat, lng}` points (straight line × #{@road_factor}, in whole meters)."
  def road_miles(from, to), do: road_meters(from, to) / 1609.344

  defp road_meters({lat1, lng1}, {lat2, lng2}), do: round(Geofencing.haversine_miles(lat1, lng1, lat2, lng2) * @road_factor * 1609.344)

  defp geocode_for(address) do
    cond do
      address =~ ~r/Washington|Pennsylvania/i -> geocode_body(@white_house, "Washington", "20500")
      address =~ ~r/Baltimore|Hollins Ferry/i -> geocode_body(@baltimore, "Baltimore", "21230")
      true -> %{"status" => "ZERO_RESULTS", "results" => []}
    end
  end

  def geocode_body({lat, lng}, city, zip, opts \\ []) do
    %{
      "status" => "OK",
      "results" => [
        Map.merge(place_result({lat, lng}, city, zip), %{
          "types" => Keyword.get(opts, :types, ["street_address"]),
          "partial_match" => Keyword.get(opts, :partial_match, false),
          "geometry" => %{
            "location" => %{"lat" => lat, "lng" => lng},
            "location_type" => Keyword.get(opts, :location_type, "ROOFTOP")
          }
        })
      ]
    }
  end

  def details_body(point, city, zip),
    do: %{"status" => "OK", "result" => place_result(point, city, zip)}

  defp place_result({lat, lng}, city, zip) do
    %{
      "formatted_address" => "Somewhere, #{city}, #{zip}",
      "types" => ["street_address"],
      "geometry" => %{"location" => %{"lat" => lat, "lng" => lng}},
      "address_components" => [
        %{"long_name" => city, "types" => ["locality", "political"]},
        %{"long_name" => zip, "types" => ["postal_code"]}
      ]
    }
  end
end
