defmodule Udo.Addresses do
  @moduledoc """
  Context module for managing user delivery addresses.
  Used by both the web address modal (LiveView) and the mobile API.
  """
  import Ecto.Query, warn: false

  alias Udo.Address
  alias Udo.{Geocoding, Geofencing}
  alias Udo.Repo

  @spec list_user_addresses(Ecto.UUID.t()) :: [Address.t()]
  def list_user_addresses(user_id) do
    Address
    |> where([a], a.user_id == ^user_id)
    |> order_by([a], desc: a.is_default, desc: a.inserted_at)
    |> Repo.all()
  end

  @spec get_default_address(Ecto.UUID.t()) :: Address.t() | nil
  def get_default_address(user_id) do
    Address
    |> where([a], a.user_id == ^user_id and a.is_default == true)
    |> limit(1)
    |> Repo.one()
  end

  @doc """
  Gets one of the user's addresses. Returns nil if it doesn't exist, belongs to
  another user, or the id isn't a valid UUID (so bad ids give 404, not a crash).
  """
  @spec get_user_address(Ecto.UUID.t(), String.t()) :: Address.t() | nil
  def get_user_address(user_id, address_id) do
    case Ecto.UUID.cast(address_id) do
      {:ok, uuid} -> Repo.get_by(Address, id: uuid, user_id: user_id)
      :error -> nil
    end
  end

  @typedoc "Why an address can't be used: outside the polygons, service paused, or not geocodable."
  @type zone_error :: {:out_of_zone, Geocoding.place()} | :paused | :geocode_failed

  @doc """
  Saves an address after checking it's inside the service area.

  Coordinates come from the server, never the client: by default any incoming
  latitude/longitude is dropped and the address is resolved from `place_id`
  (Places Details) or the `display` text (Geocoding). Pass `trusted_coords: true`
  only when the coordinates came from our own `place_details/2` call (the web modal).
  """
  @spec create_address(Ecto.UUID.t(), map(), keyword()) ::
          {:ok, Address.t()} | {:error, Ecto.Changeset.t() | zone_error()}
  def create_address(user_id, attrs, opts \\ []) do
    attrs = normalize_attrs(attrs)

    with {:ok, place} <- resolve_location(attrs, opts),
         :ok <- check_zone(place) do
      insert_address(user_id, put_coordinates(attrs, place))
    end
  end

  defp insert_address(user_id, attrs) do
    # If is_default isn't specified, automatically make the first saved address default
    requested_default? = truthy?(Map.get(attrs, "is_default"))
    make_default? = requested_default? or not has_addresses?(user_id)

    attrs =
      attrs
      |> Map.put("user_id", user_id)
      |> Map.put("is_default", make_default?)

    Repo.transaction(fn ->
      # 1. Flip any existing default address for this user to false
      if make_default?, do: clear_default_flags(user_id)

      # 2. Insert the new address
      %Address{}
      |> Address.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, address} -> address
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Updates one of the user's addresses. user_id and is_default can't be changed here.
  Client coordinates are ignored; a changed `display` is re-resolved and re-checked.
  """
  @spec update_address(Ecto.UUID.t(), String.t(), map(), keyword()) ::
          {:ok, Address.t()} | {:error, :not_found | Ecto.Changeset.t() | zone_error()}
  def update_address(user_id, address_id, attrs, opts \\ []) do
    attrs = attrs |> normalize_attrs() |> Map.drop(["user_id", "is_default"])

    case get_user_address(user_id, address_id) do
      nil ->
        {:error, :not_found}

      address ->
        if relocating?(address, attrs) do
          with {:ok, place} <- resolve_location(Map.put_new(attrs, "display", address.display), opts),
               :ok <- check_zone(place) do
            address |> Address.changeset(put_coordinates(attrs, place)) |> Repo.update()
          end
        else
          address |> Address.changeset(drop_coordinates(attrs)) |> Repo.update()
        end
    end
  end

  # A new display text or place means a new location to resolve and check.
  defp relocating?(address, attrs) do
    Map.has_key?(attrs, "place_id") or
      (Map.has_key?(attrs, "display") and attrs["display"] != address.display)
  end

  # ── Service-area check ──

  @doc """
  Makes sure a saved address has coordinates, geocoding its `display` text and
  saving the result when they're missing (addresses saved before the zone check).
  """
  @spec ensure_coordinates(Address.t()) :: {:ok, Address.t()} | {:error, :geocode_failed}
  def ensure_coordinates(%Address{latitude: lat, longitude: lng} = address)
      when is_number(lat) and is_number(lng),
      do: {:ok, address}

  def ensure_coordinates(%Address{} = address) do
    with {:ok, place} <- Geocoding.geocode_text(address.display) do
      address
      |> Address.changeset(%{"latitude" => place.lat, "longitude" => place.lng})
      |> Repo.update()
      |> case do
        {:ok, updated} -> {:ok, updated}
        {:error, _changeset} -> {:error, :geocode_failed}
      end
    end
  end

  @doc """
  One-off job: geocodes saved addresses that have no coordinates. Each one is a paid
  Google lookup, and ones Google can't find stay empty (and are tried again next run),
  so run it by hand, not on a schedule. On gigalixir:

      gigalixir ps:remote_console
      Udo.Addresses.backfill_coordinates(limit: 20)

  Options: `:limit` (default 500), `:sleep_ms` pause between lookups (default 100).
  """
  @spec backfill_coordinates(keyword()) :: %{updated: non_neg_integer(), failed: non_neg_integer()}
  def backfill_coordinates(opts \\ []) do
    limit = Keyword.get(opts, :limit, 500)
    sleep_ms = Keyword.get(opts, :sleep_ms, 100)

    addresses =
      Address
      |> where([a], is_nil(a.latitude) or is_nil(a.longitude))
      |> order_by([a], asc: a.inserted_at)
      |> limit(^limit)
      |> Repo.all()

    result =
      Enum.reduce(addresses, %{updated: 0, failed: 0}, fn address, acc ->
        if sleep_ms > 0, do: Process.sleep(sleep_ms)

        case ensure_coordinates(address) do
          {:ok, _} -> Map.update!(acc, :updated, &(&1 + 1))
          {:error, _} -> Map.update!(acc, :failed, &(&1 + 1))
        end
      end)

    IO.puts("Address backfill: #{result.updated} updated, #{result.failed} failed")
    result
  end

  @doc "Checks a saved address against the service area, backfilling its coordinates if needed."
  @spec check_saved_address(Address.t()) :: {:ok, Address.t()} | {:error, zone_error()}
  def check_saved_address(%Address{} = address) do
    with {:ok, address} <- ensure_coordinates(address) do
      case Geofencing.check_location(address.latitude, address.longitude) do
        :ok -> {:ok, address}
        {:error, :paused} -> {:error, :paused}
        {:error, :out_of_zone} -> {:error, {:out_of_zone, out_of_zone_place(address)}}
      end
    end
  end

  @doc "Checks an already-resolved place against the service area."
  @spec check_zone(Geocoding.place()) :: :ok | {:error, zone_error()}
  def check_zone(place) do
    case Geofencing.check_location(place.lat, place.lng) do
      :ok -> :ok
      {:error, :paused} -> {:error, :paused}
      {:error, :out_of_zone} -> {:error, {:out_of_zone, place}}
    end
  end

  # Saved rows don't store city/zip, so look them up for the "not in <city> yet" copy.
  # Only runs on the (rare) out-of-zone path; falls back to coordinates alone.
  defp out_of_zone_place(address) do
    base = %{lat: address.latitude, lng: address.longitude, city: nil, zip: nil, formatted: address.display}

    case Geocoding.geocode_text(address.display) do
      {:ok, place} -> %{base | city: place.city, zip: place.zip}
      {:error, _} -> base
    end
  end

  @doc """
  Resolves where an address is. Trusted coordinates (from our own Places Details
  call) are used as-is; otherwise `place_id` or the `display` text is looked up.
  """
  @spec resolve_location(map(), keyword()) :: {:ok, Geocoding.place()} | {:error, :geocode_failed}
  def resolve_location(attrs, opts \\ []) do
    attrs = normalize_attrs(attrs)
    lat = attrs["latitude"]
    lng = attrs["longitude"]

    cond do
      Keyword.get(opts, :trusted_coords, false) and is_number(lat) and is_number(lng) ->
        {:ok, %{lat: lat * 1.0, lng: lng * 1.0, city: attrs["city"], zip: attrs["zip"], formatted: attrs["display"]}}

      is_binary(attrs["place_id"]) and attrs["place_id"] != "" ->
        Geocoding.place_details(attrs["place_id"], nil)

      true ->
        Geocoding.geocode_text(attrs["display"])
    end
  end

  # Google's suggestion text has no ZIP ("..., Washington, DC, USA"); the place has it, and tax needs it.
  defp put_coordinates(attrs, place) do
    attrs
    |> then(fn a -> if is_binary(a["display"]), do: Map.update!(a, "display", &with_zip(&1, place[:zip])), else: a end)
    |> drop_coordinates()
    |> Map.merge(%{"latitude" => place.lat, "longitude" => place.lng})
  end

  defp drop_coordinates(attrs), do: Map.drop(attrs, ["latitude", "longitude", "place_id", "city", "zip"])

  @spec delete_address(Ecto.UUID.t(), String.t()) ::
          {:ok, Address.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def delete_address(user_id, address_id) do
    case get_user_address(user_id, address_id) do
      nil -> {:error, :not_found}
      address -> Repo.delete(address)
    end
  end

  def set_default_address(user_id, address_id) do
    Repo.transaction(fn ->
      case get_user_address(user_id, address_id) do
        nil ->
          Repo.rollback(:not_found)

        address ->
          # 1. Clear default status from all existing user addresses
          clear_default_flags(user_id)

          # 2. Set this specific address as default
          address
          |> Address.changeset(%{"is_default" => true})
          |> Repo.update()
          |> case do
            {:ok, updated} -> updated
            {:error, changeset} -> Repo.rollback(changeset)
          end
      end
    end)
  end

  defp clear_default_flags(user_id) do
    Address
    |> where([a], a.user_id == ^user_id and a.is_default == true)
    |> Repo.update_all(set: [is_default: false])
  end

  defp has_addresses?(user_id) do
    Address
    |> where([a], a.user_id == ^user_id)
    |> Repo.exists?()
  end

  defp normalize_attrs(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  defp truthy?(true), do: true
  defp truthy?("true"), do: true
  defp truthy?(_), do: false


  def default_address_display(user_id) do
    case get_default_address(user_id) do
      nil -> nil
      address -> address.display
    end
  end

  ## Tax address
  #
  # Saved addresses keep one line of text ("1600 Pennsylvania Ave NW, Washington, DC 20500,
  # USA", as Google formats it), not separate fields. Stripe Tax needs the state and ZIP.

  @state_zip ~r/^([A-Za-z]{2})\s+(\d{5}(?:-\d{4})?)$/
  # A plain list: `~w` would split "united states" into two words.
  @countries ["usa", "us", "united states"]

  @doc """
  An address as Stripe Tax wants it (`%{line1, city, state, postal_code, country}`), from
  the one-line text, or a store branch (`Udo.Brands.BrandLocation`). nil when there's no
  "ST 12345" part (or a branch has no state or ZIP): tax can't be worked out without it.
  """
  def tax_address(%Udo.Brands.BrandLocation{} = branch) do
    with state when is_binary(state) and state != "" <- blank(branch.state),
         zip when is_binary(zip) <- blank(branch.zip_code) do
      %{line1: blank(branch.address), city: blank(branch.city), state: String.upcase(state), postal_code: zip,
        country: blank(branch.country) |> us_country()}
    else
      _ -> nil
    end
  end

  def tax_address(text) when is_binary(text) do
    parts =
      text
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.reject(&(String.downcase(&1) in @countries))

    case Enum.find_index(parts, &Regex.match?(@state_zip, &1)) do
      nil ->
        nil

      i ->
        [_, state, zip] = Regex.run(@state_zip, Enum.at(parts, i))
        {city, street} = List.pop_at(Enum.take(parts, i), -1)
        %{line1: blank(Enum.join(street, ", ")), city: city, state: String.upcase(state), postal_code: zip, country: "US"}
    end
  end

  def tax_address(_other), do: nil

  @doc """
  A saved address whose text has no ZIP (picked from Google's suggestions before the ZIP was
  kept) gets it once: its text is looked up and the ZIP saved into it, so later checkouts
  don't ask Google again. The address as it was when there's nothing to add or the lookup fails.
  """
  def add_missing_zip(%Address{display: display} = address) do
    with nil <- tax_address(display),
         {:ok, %{zip: zip}} when is_binary(zip) <- Geocoding.geocode_text(display),
         fixed when fixed != display <- with_zip(display, zip),
         {:ok, updated} <- address |> Address.changeset(%{"display" => fixed}) |> Repo.update() do
      updated
    else
      _ -> address
    end
  end

  @doc false
  # Puts the ZIP after the state ("Washington, DC, USA" -> "Washington, DC 20003, USA") when
  # the text has a state but no ZIP. Any other text stays as it is.
  def with_zip(display, zip) when is_binary(display) and is_binary(zip) do
    parts = String.split(display, ",")

    state_at =
      if tax_address(display) == nil and zip =~ ~r/^\d{5}(-\d{4})?$/,
        do: Enum.find_index(Enum.reverse(parts), &(String.trim(&1) =~ ~r/^[A-Za-z]{2}$/ and String.downcase(String.trim(&1)) not in @countries))

    case state_at do
      nil -> display
      i -> parts |> List.update_at(length(parts) - 1 - i, &(&1 <> " " <> zip)) |> Enum.join(",")
    end
  end

  def with_zip(display, _zip), do: display

  # Branch rows say "US", "USA" or nothing.
  defp us_country(nil), do: "US"
  defp us_country(country), do: if(String.downcase(country) in @countries, do: "US", else: String.upcase(country))

  defp blank(nil), do: nil

  defp blank(text) do
    case String.trim(to_string(text)) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
