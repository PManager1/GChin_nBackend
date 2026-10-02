defmodule UdoWeb.Api.HomeFeedJSON do
  # Shape matches HomeFeedData / FeedRestaurant in the iOS app (Home.swift).
  def index(%{feed: feed}) do
    cards = Enum.map(feed.brands, &card/1)

    %{
      featured_banners: feed.banners,
      sections: for(heading <- feed.headings, do: %{heading: heading, restaurants: cards})
    }
  end

  # Rating, distance, etc. aren't tracked for brands yet; placeholders match what the app used before.
  defp card(brand) do
    %{
      id: brand.id,
      restaurantName: brand.name,
      logoURL: brand.logo_url || "",
      images: images(brand),
      rating: 4.5,
      reviewCount: 100,
      distance: 1.0,
      deliveryTime: 20,
      deliveryFee: 0.0,
      promoText: "",
      isSponsored: false,
      foodItems: [],
      isNew: false,
      phone: nil,
      tags: brand.tags || [],
      isBrandItem: true,
      isFavorited: false
    }
  end

  defp images(%{carousel_images: [_ | _] = images}), do: images
  defp images(%{logo_url: logo}) when is_binary(logo) and logo != "", do: [logo]
  defp images(_brand), do: []
end
