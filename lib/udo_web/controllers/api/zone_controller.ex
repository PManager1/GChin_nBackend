defmodule UdoWeb.Api.ZoneController do
  @moduledoc """
  Service-area endpoints for the mobile apps. Mirrors the web address modal:
  check an address right after it's picked, then (out of zone) join the waitlist.

    * POST /api/v1/addresses/check  (auth) - is this address served? + copy and contact for the waitlist screen
    * POST /api/v1/zone-interest    (auth) - join the waitlist ("Notify me")
    * POST /api/v1/check-zone       (public) - legacy point check, same path/shape the Go API had

  These checks are for the UI. Address saves and orders re-check on the server.
  """
  use UdoWeb, :controller

  alias Udo.{Addresses, Geofencing, ZoneInterests}
  alias Udo.ServiceArea.Copy

  @doc """
  Body: {street, cityStateZip} or {placeId} for a picked address, {addressId} for
  a saved one, or {latitude, longitude} for the phone's current location.
  Always 200; `inZone` tells the app which screen to show.
  """
  def check_address(conn, params) do
    user = conn.assigns.current_user

    case resolve_and_check(user, params) do
      :ok ->
        json(conn, %{inZone: true})

      {:error, :geocode_failed} ->
        json(conn, %{
          inZone: false,
          reason: "geocode_failed",
          message: Copy.geocode_failed_message()
        })

      {:error, :not_found} ->
        conn |> put_status(:not_found) |> json(%{error: "Address not found"})

      {:error, {reason, place}} ->
        json(conn, unavailable_json(user, reason, place))
    end
  end

  @doc """
  Body: {contact} (email or phone; legacy {email, phone} also accepted) plus the
  place from the check: address, city, zipCode, latitude, longitude, reason.
  201 when added, 200 with alreadyExists when the user is already on the list for that area.
  """
  def join(conn, params) do
    attrs = %{
      contact: contact_param(params),
      address: params["address"],
      city: params["city"],
      zip_code: params["zipCode"] || params["zip"],
      latitude: number(params["latitude"]),
      longitude: number(params["longitude"]),
      reason: if(params["reason"] == "paused", do: "paused", else: "out_of_zone")
    }

    case ZoneInterests.join(conn.assigns.current_user.id, attrs) do
      {:ok, :joined} ->
        conn
        |> put_status(:created)
        |> json(%{success: true, status: "joined", message: Copy.joined_message()})

      {:ok, :already} ->
        json(conn, %{
          success: true,
          status: "already",
          alreadyExists: true,
          message: Copy.already_message(attrs.city)
        })

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          error: "invalid_contact",
          message: "Enter a valid email or phone number.",
          details: errors(changeset)
        })
    end
  end

  @doc """
  POST /api/v1/check-zone {latitude, longitude} => {insideZone}. Public, with the
  Go API's response shape, so app builds released before the udo3 move keep working.
  """
  def check_zone(conn, params) do
    case Geofencing.check_location(number(params["latitude"]), number(params["longitude"])) do
      :ok ->
        json(conn, %{insideZone: true})

      {:error, :paused} ->
        json(conn, %{insideZone: false, paused: true, message: Copy.paused_message()})

      {:error, :out_of_zone} ->
        json(conn, %{insideZone: false, message: Copy.out_of_zone_message(nil)})
    end
  end

  # ── Private ──

  defp resolve_and_check(user, %{"addressId" => id}) when is_binary(id) and id != "" do
    case Addresses.get_user_address(user.id, id) do
      nil ->
        {:error, :not_found}

      address ->
        case Addresses.check_saved_address(address) do
          {:ok, _} -> :ok
          {:error, :paused} -> {:error, {:paused, saved_place(address)}}
          {:error, other} -> {:error, other}
        end
    end
  end

  defp resolve_and_check(_user, params) do
    display = display(params)
    place_id = params["placeId"]

    if is_nil(display) and place_id in [nil, ""] do
      check_point(number(params["latitude"]), number(params["longitude"]))
    else
      with {:ok, place} <-
             Addresses.resolve_location(%{"display" => display, "place_id" => place_id}),
           :ok <- check_place(Map.put(place, :formatted, display || place.formatted)) do
        :ok
      end
    end
  end

  # Phone's current location: a plain point check (informational, like check-zone)
  defp check_point(lat, lng) when is_float(lat) and is_float(lng) do
    place = %{lat: lat, lng: lng, city: nil, zip: nil, formatted: nil}

    case Geofencing.check_location(lat, lng) do
      :ok -> :ok
      {:error, reason} -> {:error, {reason, place}}
    end
  end

  defp check_point(_lat, _lng), do: {:error, :geocode_failed}

  defp check_place(place) do
    case Addresses.check_zone(place) do
      :ok -> :ok
      {:error, {:out_of_zone, place}} -> {:error, {:out_of_zone, place}}
      {:error, :paused} -> {:error, {:paused, place}}
    end
  end

  defp saved_place(address),
    do: %{
      lat: address.latitude,
      lng: address.longitude,
      city: nil,
      zip: nil,
      formatted: address.display
    }

  # Everything the app's "not here yet" screen needs in one response.
  defp unavailable_json(user, reason, place) do
    {heading, message, detail} =
      case reason do
        :out_of_zone ->
          {Copy.out_of_zone_message(place[:city]), Copy.out_of_zone_message(place[:city]),
           Copy.out_of_zone_body()}

        :paused ->
          {Copy.paused_heading(), Copy.paused_message(), Copy.paused_message()}
      end

    %{
      inZone: false,
      reason: to_string(reason),
      address: place[:formatted],
      city: place[:city],
      zip: place[:zip],
      latitude: place[:lat],
      longitude: place[:lng],
      heading: heading,
      message: message,
      detail: detail,
      contact: ZoneInterests.default_contact(user),
      alreadyOnList: ZoneInterests.on_list?(user.id, place)
    }
  end

  defp display(params) do
    [params["street"], params["cityStateZip"]]
    |> Enum.map(&(to_string(&1 || "") |> String.trim()))
    |> Enum.reject(&(&1 == ""))
    |> case do
      [] -> nil
      parts -> Enum.join(parts, ", ")
    end
  end

  defp contact_param(params) do
    Enum.find_value(["contact", "email", "phone"], fn key ->
      case params[key] do
        value when is_binary(value) and value != "" -> value
        _ -> nil
      end
    end)
  end

  defp number(value) when is_number(value), do: value * 1.0

  defp number(value) when is_binary(value) do
    case Float.parse(value) do
      {f, _} -> f
      :error -> nil
    end
  end

  defp number(_value), do: nil

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)
  end
end
