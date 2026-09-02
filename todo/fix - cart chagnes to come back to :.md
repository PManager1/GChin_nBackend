chagnes to come back to : 
from storefront_layout.ex 
in line 74 


<button
        phx-click={@on_toggle_cart}
        class="relative flex h-9 w-9 items-center justify-center rounded-lg text-gray-500 transition hover:bg-gray-100 hover:text-gray-700"
      >
        <CC.icon name="hero-shopping-bag" class="size-5" />
        <!-- <%= if @cart.total_items > 0 do %> -->
        <%= if Udo.Cart.total_items(@cart) > 0 do %>
          <span class="absolute -right-0.5 -top-0.5 flex h-4.5 w-4.5 items-center justify-center rounded-full bg-orange-500 text-[10px] font-bold text-white">
           <!--  {@cart.total_items} -->
            {Udo.Cart.total_items(@cart)}
          </span>
        <% end %>
      </button>

      =======

      home_live.ex

      original :
      promoTag: Map.get(brand, :tags, []) |> Enum.at(0) || "",


232

# defp map_brand_to_store(brand) do
  #   %{
  #     id: Map.get(brand, :id, Map.get(brand, "id", "")),
  #     name: Map.get(brand, :name, Map.get(brand, "name", "Unknown")),
  #     image:
  #       Map.get(
  #         brand,
  #         :logoUrl,
  #         Map.get(brand, :logo, Map.get(brand, :bannerUrl, Map.get(brand, :image, "")))
  #       ),
  #     rating: Map.get(brand, :rating, "4.5"),
  #     reviews: Map.get(brand, :reviews, "100+"),
  #     eta: Map.get(brand, :eta, "20-35 min"),
  #     deliveryFee: Map.get(brand, :deliveryFee, "$0 Delivery Fee"),
  #     # promoTag: Map.get(brand, :tags, []) |> Enum.at(0) || "",
  #     promoTag: (Map.get(brand || %{}, :tags) || []) |> Enum.at(0) || "",
  #     brandType: Map.get(brand, :brandType, Map.get(brand, :type, "restaurant")),
  #     type: Map.get(brand, :type, "restaurant"),
  #     badge: ""
  #   }
  # end



remove this shit from everywhere :


about: "",
      handle: "",
      service: "",
      years_experience: "",
      flat_fee: "",
      hourly_rate: "",
      rating: nil,
      reviews_count: 0,
      badges: [],
      

      