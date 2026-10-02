defmodule UdoWeb.BrandJSON do
  def index(%{brands: brands}) do
    for(brand <- brands, do: data(brand))
  end

  def show(%{brand: brand}) do
    data(brand)
  end

  defp data(brand) do
    %{
      id: brand.id,
      name: brand.name,
      brandType: brand.brand_type,
      logoUrl: brand.logo_url,
      bannerUrl: brand.banner_url,
      isActive: brand.is_active,
      countries: brand.countries,
      tags: brand.tags,
      carouselImages: brand.carousel_images,
      imageTags: brand.image_tags || %{},
      acceptOnlineOrders: brand.accept_online_orders,
      botOrdering: brand.bot_ordering,
      manualLocationCount: brand.manual_location_count,
      automationStatus: brand.automation_status,
      automationNotes: brand.automation_notes
    }
  end
end
