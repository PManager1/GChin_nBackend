defmodule UdoWeb.Api.AddressJSON do
  @moduledoc """
  JSON for the mobile apps, matching the iOS `Address` struct:
  a plain array for index, a plain object for show, camelCase keys.
  """
  alias Udo.Address

  def index(%{addresses: addresses}), do: Enum.map(addresses, &data/1)

  def show(%{address: address}), do: data(address)

  defp data(%Address{} = a) do
    {street, city_state_zip} = split_display(a.display)

    %{
      id: a.id,
      userId: a.user_id,
      street: street,
      cityStateZip: city_state_zip,
      display: a.display,
      # iOS decodes these as non-optional Doubles; 0.0 means "unknown"
      # (addresses saved from the web don't have coordinates yet).
      latitude: a.latitude || 0.0,
      longitude: a.longitude || 0.0,
      gateCode: a.gate_code,
      label: a.label,
      addressType: a.address_type,
      deliveryPreference: a.delivery_preference,
      deliveryInstructions: a.instructions,
      unitNumber: a.unit_number,
      isGifting: a.is_gifting || false,
      isDefault: a.is_default || false,
      createdAt: iso8601(a.inserted_at),
      updatedAt: iso8601(a.updated_at)
    }
  end

  # "2323 Wisconsin Avenue Northwest, Washington, DC, USA"
  #   => {"2323 Wisconsin Avenue Northwest", "Washington, DC, USA"}
  defp split_display(nil), do: {"", ""}

  defp split_display(display) do
    case String.split(display, ",", parts: 2) do
      [street, rest] -> {String.trim(street), String.trim(rest)}
      [street] -> {String.trim(street), ""}
    end
  end

  defp iso8601(nil), do: ""
  defp iso8601(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp iso8601(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
end
