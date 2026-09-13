defmodule UdoWeb.BrandLocationJSON do
  alias Udo.Brands.BrandLocation

  def index(%{brand_locations: brand_locations}) do
    %{data: for(brand_location <- brand_locations, do: data(brand_location))}
  end

  def show(%{brand_location: brand_location}) do
    %{data: data(brand_location)}
  end

  defp data(%BrandLocation{} = loc) do
    %{
      id: loc.id,
      brandId: loc.brand_id,
      brandType: loc.brand_type,
      storeNumber: loc.store_number,
      name: loc.name,
      address: loc.address,
      city: loc.city,
      state: loc.state,
      zipCode: loc.zip_code,
      country: loc.country,
      # Include both naming conventions for map components
      lat: loc.latitude,
      lng: loc.longitude,
      latitude: loc.latitude,
      longitude: loc.longitude,
      hours: loc.hours || %{},
      deliveryRadius: loc.delivery_radius,
      deliveryEnabled: loc.delivery_enabled,
      pickupEnabled: loc.pickup_enabled,
      isActive: loc.is_active,
      createdAt: loc.inserted_at,
      updatedAt: loc.updated_at
    }
  end
end
