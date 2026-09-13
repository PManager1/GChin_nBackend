defmodule UdoWeb.BrandLocationJSON do
  alias Udo.Brands.BrandLocation

  def index(%{brand_locations: brand_locations}) do
    %{data: for(brand_location <- brand_locations, do: data(brand_location))}
  end

  def show(%{brand_location: brand_location}) do
    %{data: data(brand_location)}
  end

  defp data(%BrandLocation{} = brand_location) do
    %{
      id: brand_location.id,
      brandId: brand_location.brand_id,
      brandType: brand_location.brand_type,
      storeNumber: brand_location.store_number,
      name: brand_location.name,
      address: brand_location.address,
      city: brand_location.city,
      state: brand_location.state,
      zipCode: brand_location.zip_code,
      country: brand_location.country,
      latitude: brand_location.latitude,
      longitude: brand_location.longitude,
      hours: brand_location.hours || %{},
      deliveryRadius: brand_location.delivery_radius,
      deliveryEnabled: brand_location.delivery_enabled,
      pickupEnabled: brand_location.pickup_enabled,
      isActive: brand_location.is_active,
      createdAt: brand_location.inserted_at,
      updatedAt: brand_location.updated_at
    }
  end
end
