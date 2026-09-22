defmodule UdoWeb.CategoryConfig do
  @type category :: %{
          label: String.t(),
          img: String.t(),
          keywords: [String.t()],
          rounded: boolean(),
          fit: String.t() | nil,
          subcategories: [String.t()],
          api_key: String.t() | nil
        }

  @spec categories() :: [category()]
  def categories do
    [
      %{
        label: "Produce",
        img: "/images/ribbon-images/p1_card_1.jpg",
        keywords: ["produce", "veg", "fruit"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "produce"
      },
      %{
        label: "Dairy & Eggs",
        img: "/images/ribbon-images/MILK.jpeg",
        keywords: ["dairy", "eggs", "milk"],
        rounded: true,
        fit: "object-contain",
        subcategories: [
          "Cheese",
          "Milk",
          "Eggs",
          "Yogurt",
          "Butter",
          "Cream Cheese",
          "Creamer",
          "Milk Alternatives",
          "Whipping Cream",
          "Sour Cream",
          "Flavored Milk",
          "Cottage Cheese"
        ],
        api_key: "dairy-eggs"
      },
      %{
        label: "Bakery",
        img: "/images/ribbon-images/crissant2.jpg",
        keywords: ["bakery", "bread"],
        rounded: true,
        fit: nil,
        subcategories: [
          "Bread",
          "Desserts",
          "Buns",
          "Tortillas & Wraps",
          "Bagels",
          "Rolls",
          "English Muffins",
          "Break & Bake"
        ],
        api_key: "bakery"
      },
      %{
        label: "Deli",
        img: "/images/ribbon-images/d1_card.jpg",
        keywords: ["Deli", "deli"],
        rounded: true,
        fit: nil,
        subcategories: [
          "Turkey",
          "Ham",
          "Bacon",
          "Salami",
          "Beef",
          "Chicken",
          "Pepperoni",
          "Bologna",
          "Proscuitto",
          "Other"
        ],
        api_key: "deli"
      },
      %{
        label: "Meat",
        img: "/images/ribbon-images/meatp.jpg",
        keywords: ["meat", "poultry", "deli"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "meat"
      },
      %{
        label: "Sea Food",
        img: "/images/ribbon-images/sf7_card.jpg",
        keywords: ["Sea Food", "meat", "sea food"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "sea-food"
      },
      # %{
      #   label: "Frozen",
      #   img: "/images/ribbon-images/frozenVegi_card.jpg",
      #   keywords: ["frozen"],
      #   rounded: true,
      #   fit: nil,
      #   subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
      #   api_key: "frozen-foods"
      # },
       %{
        label: "Frozen",
        img: "/images/ribbon-images/frozenVegi_card.jpg",
        keywords: ["frozen"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "frozenFoods"
      },
      %{
        label: "Pantry Essentials",
        img: "/images/ribbon-images/c5_card.jpg",
        keywords: ["Canned"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "pantry-essentials"
      },
      %{
        label: "Candy",
        img: "/images/ribbon-images/Candy_detail.jpg",
        keywords: ["Candy"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "candy"
      },
      %{
        label: "Snacks",
        img: "/images/ribbon-images/Snacks.jpg",
        keywords: ["Snacks"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "Snacks"
      },
      %{
        label: "Condiments & Similar",
        img: "/images/ribbon-images/c4_card.jpg",
        keywords: ["Snacks", "sauces"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "Condiments"
      },
      %{
        label: "Beverages",
        img: "/images/ribbon-images/j4_card.jpg",
        keywords: ["drink", "beverage", "soda"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "beverages"
      },
      %{
        label: "Alcohal",
        img: "/images/ribbon-images/Alcohal_1.jpg",
        keywords: ["alcohal", "Alcohal", "soda"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "beverages"
      },
      %{
        label: "Beauty",
        img: "/images/ribbon-images/lipstick.jpg",
        keywords: ["Beauty"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "personal-care"
      },
      %{
        label: "House hold items",
        img: "/images/ribbon-images/tide2.jpg",
        keywords: ["frozenHouse hold items"],
        rounded: false,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "household-essentials"
      },
      %{
        label: "Child Care",
        img: "/images/ribbon-images/BabyChild_detail.jpg",
        keywords: ["Child Care"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "baby-items"
      },
      %{
        label: "Personal care",
        img: "/images/ribbon-images/Comb.jpg",
        keywords: ["Personal care"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "personal-care"
      },
      %{
        label: "Electronics",
        img: "/images/ribbon-images/i2_card.jpg",
        keywords: ["Electronics"],
        rounded: false,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: nil
      },
      %{
        label: "Pet Care",
        img: "/images/ribbon-images/PEtMed_detail.jpg",
        keywords: ["Pet Care", "pet", "pet supply"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "pet-supplies"
      },
      %{
        label: "Vitamins",
        img: "/images/ribbon-images/vit5.jpg",
        keywords: ["Vitamins"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "personal-care"
      },
      %{
        label: "Medicine",
        img: "/images/ribbon-images/Med_detail.jpg",
        keywords: ["Medicine"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: "personal-care"
      },
      %{
        label: "Flower & Plants",
        img: "/images/ribbon-images/Plt2.jpg",
        keywords: ["Flower & Plants"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: nil
      },
      %{
        label: "Outdoor",
        img: "/images/ribbon-images/o3_card.jpg",
        keywords: ["Outdoor"],
        rounded: true,
        fit: nil,
        subcategories: ["Fruit", "Vegetables", "Leaf Greens", "Herbs", "Lettuce Mix"],
        api_key: nil
      }
    ]
  end


    @spec get_category(String.t()) :: map() | nil
  def get_category(label) do
    Enum.find(categories(), fn c -> c.label == label end)
  end

  @spec slugify(String.t()) :: String.t()
  def slugify(label) do
    label
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  @doc "Returns the API identifier/slug for a given category map."
  @spec category_key(category()) :: String.t()
  def category_key(%{api_key: key}) when is_binary(key) and key != "", do: key
  def category_key(%{label: label}), do: slugify(label)

  @doc "Looks up a category struct by its backend api_key or slug."
  @spec get_category_by_key(String.t()) :: category() | nil
  def get_category_by_key(key) do
    Enum.find(categories(), fn c -> category_key(c) == key end)
  end

end
