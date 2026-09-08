defmodule UdoWeb.Api.AddressJSON do
  alias Udo.Address

  def index(%{addresses: addresses}) do
    %{data: for(address <- addresses, do: data(address))}
  end

  def show(%{address: address}) do
    %{data: data(address)}
  end

  defp data(%Address{} = address) do
    %{
      id: address.id,
      display: address.display,
      address_type: address.address_type,
      unit_number: address.unit_number,
      instructions: address.instructions,
      delivery_preference: address.delivery_preference,
      is_gifting: address.is_gifting,
      is_default: address.is_default,
      inserted_at: address.inserted_at,
      updated_at: address.updated_at
    }
  end
end
