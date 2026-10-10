defmodule Udo.Geocoding do
  @moduledoc """
  Google Places / Geocoding calls used to turn an address into coordinates.

    * `autocomplete/2` - typeahead suggestions for the address modal
    * `place_details/2` - coordinates for a suggestion the user picked
    * `geocode_text/1` - coordinates for free text (API saves, legacy rows)
    * `road_miles/3` - driving miles between two points (Routes API), for pricing

  All three return `{:error, :geocode_failed}` on any failure, and callers fail
  closed. `autocomplete/2` and `place_details/2` share a session token so Google
  bills the typeahead and the pick as one session.

  Tests stub Google with `Req.Test` via `config :udo, :geocoding_req_options`.
  """
  require Logger

  @autocomplete_url "https://maps.googleapis.com/maps/api/place/autocomplete/json"
  @details_url "https://maps.googleapis.com/maps/api/place/details/json"
  @geocode_url "https://maps.googleapis.com/maps/api/geocode/json"
  @routes_url "https://routes.googleapis.com/directions/v2:computeRoutes"
  @meters_per_mile 1609.344

  # Biases toward the DC area so in-zone results come first, without excluding the rest.
  @location_bias "circle:100000@38.9072,-77.0369"

  # Only street-level geocode results count; a city or zip match is too loose to check a zone.
  @precise_location_types ~w(ROOFTOP RANGE_INTERPOLATED)
  @precise_types ~w(street_address premise subpremise)

  @type place :: %{
          lat: float(),
          lng: float(),
          city: String.t() | nil,
          zip: String.t() | nil,
          formatted: String.t() | nil
        }

  @doc "Address suggestions as `[%{description, place_id}]`. Returns [] on any failure."
  @spec autocomplete(String.t(), String.t() | nil) :: [
          %{description: String.t(), place_id: String.t()}
        ]
  def autocomplete(input, session_token) do
    params =
      [input: input, components: "country:us", locationbias: @location_bias]
      |> put_session(session_token)

    case get(@autocomplete_url, params) do
      {:ok, %{"status" => status, "predictions" => predictions}}
      when status in ["OK", "ZERO_RESULTS"] ->
        for %{"description" => d, "place_id" => id} <- predictions,
            do: %{description: d, place_id: id}

      other ->
        log_failure("autocomplete", input, other)
        []
    end
  end

  @doc """
  Coordinates, city and zip for a place the user picked from `autocomplete/2`.
  The user chose a specific place, so no precision filter is applied.
  """
  @spec place_details(String.t(), String.t() | nil) :: {:ok, place()} | {:error, :geocode_failed}
  def place_details(place_id, session_token) when is_binary(place_id) and place_id != "" do
    params =
      [place_id: place_id, fields: "geometry,address_component,formatted_address,type"]
      |> put_session(session_token)

    case get(@details_url, params) do
      {:ok, %{"status" => "OK", "result" => result}} ->
        Logger.info("[Geocoding] place_details types=#{inspect(result["types"])}")
        to_place(result)

      other ->
        log_failure("place_details", place_id, other)
        {:error, :geocode_failed}
    end
  end

  def place_details(_place_id, _session_token), do: {:error, :geocode_failed}

  @doc """
  Geocodes a full address line. Rejects loose matches (partial, approximate or
  not street-level) so "123 Main St" can't resolve to some other city's Main St.
  """
  @spec geocode_text(String.t() | nil) :: {:ok, place()} | {:error, :geocode_failed}
  def geocode_text(text) when is_binary(text) do
    case String.trim(text) do
      "" ->
        {:error, :geocode_failed}

      address ->
        case get(@geocode_url, address: address, components: "country:US") do
          {:ok, %{"status" => "OK", "results" => [result | _]}} ->
            if precise?(result) do
              to_place(result)
            else
              log_failure("geocode_text", address, {:loose_match, loose_reason(result)})
              {:error, :geocode_failed}
            end

          other ->
            log_failure("geocode_text", address, other)
            {:error, :geocode_failed}
        end
    end
  end

  def geocode_text(_text), do: {:error, :geocode_failed}

  @doc """
  Driving miles from `from` to `to` (`{lat, lng}` each), on the normal route
  without traffic, so the same two points always give the same miles.
  `polyline: true` also returns the route line (the admin map only; checkout
  asks for the distance alone). 3 s timeout, no retry: callers fall back.
  Returns `{:ok, %{miles: float, polyline: String.t() | nil}}` or `{:error, reason}`.
  Never logs the points.
  """
  def road_miles(from, to, opts \\ [])

  def road_miles({from_lat, from_lng}, {to_lat, to_lng}, opts) do
    fields = if opts[:polyline], do: "routes.distanceMeters,routes.polyline.encodedPolyline", else: "routes.distanceMeters"

    body = %{
      origin: %{location: %{latLng: %{latitude: from_lat, longitude: from_lng}}},
      destination: %{location: %{latLng: %{latitude: to_lat, longitude: to_lng}}},
      travelMode: "DRIVE",
      routingPreference: "TRAFFIC_UNAWARE"
    }

    with key when is_binary(key) and key != "" <- api_key() || {:error, :missing_api_key},
         {:ok, %{"routes" => [%{"distanceMeters" => meters} = route | _]}} when is_number(meters) <-
           post(@routes_url, body, [{"x-goog-api-key", key}, {"x-goog-fieldmask", fields}]) do
      {:ok, %{miles: meters / @meters_per_mile, polyline: get_in(route, ["polyline", "encodedPolyline"])}}
    else
      {:error, reason} = error ->
        Logger.warning("[Geocoding] road_miles failed: #{inspect(reason, limit: 5, printable_limit: 200)}")
        error

      other ->
        Logger.warning("[Geocoding] road_miles failed: no route (#{inspect(other, limit: 3, printable_limit: 100)})")
        {:error, :no_route}
    end
  end

  def road_miles(_from, _to, _opts), do: {:error, :no_route}

  # ── Private ──

  defp post(url, body, headers) do
    opts =
      [url: url, json: body, headers: headers, receive_timeout: 3_000, retry: false]
      |> Keyword.merge(Application.get_env(:udo, :geocoding_req_options, []))

    case Req.post(opts) do
      {:ok, %{status: 200, body: body}} when is_map(body) -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp get(url, params) do
    case api_key() do
      key when is_binary(key) and key != "" -> do_get(url, Keyword.put(params, :key, key))
      _ -> {:error, :missing_api_key}
    end
  end

  defp do_get(url, params) do
    opts =
      [
        url: url,
        params: params,
        receive_timeout: 5_000,
        retry: :transient,
        max_retries: 1
      ]
      |> Keyword.merge(Application.get_env(:udo, :geocoding_req_options, []))

    case Req.get(opts) do
      {:ok, %{status: 200, body: body}} when is_map(body) -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  # Set from GOOGLE_MAPS_API_KEY in config/runtime.exs (udo3/.env in dev)
  defp api_key, do: Application.get_env(:udo, :google_maps_api_key)

  defp put_session(params, token) when is_binary(token) and token != "",
    do: Keyword.put(params, :sessiontoken, token)

  defp put_session(params, _token), do: params

  defp precise?(result) do
    result["partial_match"] != true and
      get_in(result, ["geometry", "location_type"]) in @precise_location_types and
      Enum.any?(result["types"] || [], &(&1 in @precise_types))
  end

  defp loose_reason(result) do
    %{
      partial_match: result["partial_match"] == true,
      location_type: get_in(result, ["geometry", "location_type"]),
      types: result["types"]
    }
  end

  defp to_place(result) do
    case get_in(result, ["geometry", "location"]) do
      %{"lat" => lat, "lng" => lng} when is_number(lat) and is_number(lng) ->
        components = parse_components(result["address_components"] || [])

        {:ok,
         %{
           lat: lat * 1.0,
           lng: lng * 1.0,
           city: components.city,
           zip: components.zip,
           formatted: result["formatted_address"]
         }}

      _ ->
        {:error, :geocode_failed}
    end
  end

  # City falls back through the component types Google uses outside plain cities
  # (e.g. NYC boroughs come back as sublocality).
  defp parse_components(components) do
    find = fn type ->
      Enum.find_value(components, fn c -> type in (c["types"] || []) && c["long_name"] end)
    end

    %{
      city:
        find.("locality") || find.("sublocality") || find.("postal_town") ||
          find.("administrative_area_level_3"),
      zip: find.("postal_code")
    }
  end

  defp log_failure(call, input, reason) do
    Logger.warning(
      "[Geocoding] #{call} failed for #{inspect(String.slice(to_string(input), 0, 60))}: " <>
        inspect(reason, limit: 5, printable_limit: 200)
    )
  end
end
