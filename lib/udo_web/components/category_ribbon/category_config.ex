defmodule UdoWeb.CategoryConfig do
  @type category :: %{
          label: String.t(),
          img: String.t(),
          keywords: [String.t()],
          rounded: boolean(),
          fit: String.t() | nil,
          subcategories: [String.t() | %{label: String.t(), terms: [String.t()]}],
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
        subcategories: [
          %{label: "Fruit", terms: ["apple", "banana", "orange", "berr", "grape", "lemon", "lime", "pear", "peach", "mango", "pineapple", "melon", "avocado", "cherr", "kiwi", "plum"]},
          %{label: "Vegetables", terms: ["tomato", "potato", "onion", "carrot", "pepper", "broccoli", "cucumber", "celery", "zucchini", "squash", "corn", "mushroom", "garlic", "cauliflower", "bean"]},
          %{label: "Leaf Greens", terms: ["spinach", "kale", "arugula", "chard", "collard", "cabbage", "bok choy"]},
          %{label: "Herbs", terms: ["basil", "cilantro", "parsley", "mint", "dill", "thyme", "rosemary", "ginger"]},
          %{label: "Lettuce Mix", terms: ["lettuce", "romaine", "salad", "spring mix", "iceberg"]}
        ],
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
          %{label: "Milk Alternatives", terms: ["almond milk", "oat milk", "soy milk", "coconut milk"]},
          %{label: "Whipping Cream", terms: ["whipping", "whipped", "heavy cream"]},
          "Sour Cream",
          %{label: "Flavored Milk", terms: ["chocolate milk", "strawberry milk"]},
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
          %{label: "Desserts", terms: ["cake", "cookie", "pie", "brownie", "muffin", "donut", "cupcake"]},
          "Buns",
          %{label: "Tortillas & Wraps", terms: ["tortilla", "wrap", "pita", "naan"]},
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
          %{label: "Prosciutto", terms: ["prosciutto"]}
        ],
        api_key: "deli"
      },
      %{
        label: "Meat",
        img: "/images/ribbon-images/meatp.jpg",
        keywords: ["meat", "poultry", "deli"],
        rounded: true,
        fit: nil,
        subcategories: [
          "Chicken",
          %{label: "Beef", terms: ["beef", "steak", "ground chuck", "sirloin"]},
          %{label: "Pork", terms: ["pork", "bacon", "sausage", "ham"]},
          "Turkey",
          "Lamb"
        ],
        api_key: "meat"
      },
      %{
        label: "Sea Food",
        img: "/images/ribbon-images/sf7_card.jpg",
        keywords: ["Sea Food", "meat", "sea food"],
        rounded: true,
        fit: nil,
        subcategories: [
          "Salmon",
          "Shrimp",
          "Tuna",
          %{label: "White Fish", terms: ["tilapia", "cod", "pollock", "haddock", "swai", "catfish"]},
          %{label: "Shellfish", terms: ["crab", "lobster", "scallop", "clam", "mussel", "oyster"]}
        ],
        api_key: "meat"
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
        subcategories: [
          %{label: "Vegetables", terms: ["vegetable", "peas", "corn", "broccoli", "spinach", "green bean", "stir fry"]},
          %{label: "Fruit", terms: ["fruit", "berr", "mango", "peach", "cherr", "pineapple"]},
          "Pizza",
          %{label: "Meals", terms: ["meal", "dinner", "entree", "bowl", "lasagna", "burrito"]},
          %{label: "Ice Cream", terms: ["ice cream", "gelato", "frozen yogurt", "popsicle", "sorbet"]},
          %{label: "Breakfast", terms: ["waffle", "pancake", "breakfast", "french toast"]}
        ],
        api_key: "frozenFoods"
      },
      %{
        label: "Pantry-Essentials",
        img: "/images/ribbon-images/c5_card.jpg",
        keywords: ["Canned"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Canned Goods", terms: ["canned", "can ", "soup", "chili", "tuna"]},
          %{label: "Pasta & Rice", terms: ["pasta", "spaghetti", "penne", "macaroni", "noodle", "rice", "quinoa"]},
          %{label: "Baking", terms: ["flour", "sugar", "baking", "yeast", "cake mix", "brownie mix", "vanilla"]},
          %{label: "Oils & Vinegar", terms: ["oil", "vinegar", "cooking spray"]},
          %{label: "Spices & Seasonings", terms: ["spice", "seasoning", "salt", "pepper", "cinnamon", "paprika", "garlic powder"]},
          %{label: "Breakfast & Cereal", terms: ["cereal", "oat", "granola", "pancake mix", "syrup"]},
          %{label: "Spreads", terms: ["peanut butter", "almond butter", "hazelnut", "jam", "jelly", "honey", "preserves"]},
          %{label: "Beans & Grains", terms: ["bean", "lentil", "chickpea", "barley"]}
        ],
        api_key: "pantryEssentials"
      },
      %{
        label: "Candy",
        img: "/images/ribbon-images/Candy_detail.jpg",
        keywords: ["Candy"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Chocolate", terms: ["chocolate", "cocoa", "truffle"]},
          %{label: "Gummies", terms: ["gummy", "gummies", "gummi"]},
          %{label: "Hard Candy", terms: ["hard candy", "lollipop", "mint", "drops"]},
          %{label: "Sour Candy", terms: ["sour"]},
          %{label: "Gum", terms: ["gum"]},
          %{label: "Licorice", terms: ["licorice", "twizzler"]}
        ],
        api_key: "candy"
      },
      %{
        label: "Snacks",
        img: "/images/ribbon-images/Snacks.jpg",
        keywords: ["Snacks"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Chips", terms: ["chip", "crisps", "tortilla chip"]},
          "Crackers",
          %{label: "Cookies", terms: ["cookie", "biscuit", "wafer"]},
          %{label: "Nuts & Seeds", terms: ["nut", "almond", "cashew", "peanut", "pistachio", "seed", "trail mix"]},
          "Popcorn",
          %{label: "Pretzels", terms: ["pretzel"]},
          %{label: "Snack Bars", terms: ["bar", "granola bar", "protein bar"]},
          %{label: "Dried Fruit", terms: ["dried", "raisin", "fruit snack"]}
        ],
        api_key: "Snacks"
      },
      %{
        label: "Condiments & Similar",
        img: "/images/ribbon-images/c4_card.jpg",
        keywords: ["Snacks", "sauces"],
        rounded: true,
        fit: nil,
        subcategories: [
          "Ketchup",
          "Mustard",
          %{label: "Mayo", terms: ["mayo", "mayonnaise", "aioli"]},
          %{label: "Salad Dressing", terms: ["dressing", "vinaigrette", "ranch"]},
          %{label: "Hot Sauce", terms: ["hot sauce", "sriracha", "chili sauce"]},
          %{label: "BBQ & Marinades", terms: ["bbq", "barbecue", "marinade", "teriyaki", "soy sauce"]},
          %{label: "Pasta Sauce", terms: ["pasta sauce", "marinara", "alfredo", "pesto", "tomato sauce"]},
          %{label: "Salsa & Dips", terms: ["salsa", "dip", "hummus", "queso", "guacamole"]},
          %{label: "Pickles & Olives", terms: ["pickle", "olive", "relish"]}
        ],
        api_key: "Condiments"
      },
      %{
        label: "Beverages",
        img: "/images/ribbon-images/j4_card.jpg",
        keywords: ["drink", "beverage", "soda"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Water", terms: ["water", "sparkling", "seltzer"]},
          %{label: "Soda", terms: ["soda", "cola", "pop", "ginger ale"]},
          %{label: "Juice", terms: ["juice", "lemonade", "cider"]},
          "Coffee",
          "Tea",
          %{label: "Sports & Energy", terms: ["sports drink", "energy", "electrolyte", "gatorade"]},
          %{label: "Drink Mixes", terms: ["drink mix", "powder", "concentrate"]}
        ],
        api_key: "beverages"
      },
      %{
        label: "Alcohal",
        img: "/images/ribbon-images/Alcohal_1.jpg",
        keywords: ["alcohal", "Alcohal", "soda"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Beer", terms: ["beer", "lager", "ale", "ipa", "stout", "pilsner"]},
          %{label: "Wine", terms: ["wine", "cabernet", "merlot", "chardonnay", "pinot", "sauvignon", "rosé", "rose", "prosecco", "champagne"]},
          %{label: "Spirits", terms: ["vodka", "whiskey", "whisky", "bourbon", "rum", "tequila", "gin", "brandy"]},
          %{label: "Hard Seltzer & Cider", terms: ["hard seltzer", "hard cider", "cider"]},
          %{label: "Mixers", terms: ["mixer", "tonic", "margarita mix", "bitters"]}
        ],
        api_key: "alcohal"
      },
      %{
        label: "Beauty",
        img: "/images/ribbon-images/lipstick.jpg",
        keywords: ["Beauty"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Makeup", terms: ["lipstick", "mascara", "foundation", "eyeliner", "blush", "makeup", "concealer", "lip gloss"]},
          %{label: "Skin Care", terms: ["moisturizer", "lotion", "cleanser", "serum", "face wash", "sunscreen"]},
          %{label: "Nails", terms: ["nail", "polish"]},
          %{label: "Fragrance", terms: ["perfume", "fragrance", "cologne", "body spray"]}
        ],
        api_key: "personal-care"
      },
      %{
        label: "House hold",
        img: "/images/ribbon-images/tide2.jpg",
        keywords: ["household", "household items", "household essentials"],
        rounded: false,
        fit: nil,
        subcategories: [
          %{label: "Laundry", terms: ["laundry", "detergent", "fabric softener", "dryer sheet", "bleach"]},
          %{label: "Cleaning", terms: ["cleaner", "disinfect", "wipes", "spray", "sponge", "scrub"]},
          %{label: "Paper Goods", terms: ["paper towel", "toilet paper", "tissue", "napkin", "bath tissue"]},
          %{label: "Dish Care", terms: ["dish", "dishwasher"]},
          %{label: "Trash & Storage", terms: ["trash bag", "garbage", "foil", "plastic wrap", "zip", "storage bag"]},
          %{label: "Batteries & Bulbs", terms: ["battery", "batteries", "light bulb", "bulb"]}
        ],
        api_key: "household-essentials"
      },
      %{
        label: "Child Care",
        img: "/images/ribbon-images/BabyChild_detail.jpg",
        keywords: ["Child Care"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Diapers & Wipes", terms: ["diaper", "wipes", "pull-ups", "training pants"]},
          %{label: "Baby Food", terms: ["baby food", "puree", "puffs", "pouch", "teether"]},
          %{label: "Formula", terms: ["formula", "infant"]},
          %{label: "Baby Care", terms: ["baby wash", "baby lotion", "baby shampoo", "rash", "baby powder"]}
        ],
        api_key: "baby"
      },
      %{
        label: "Personal care",
        img: "/images/ribbon-images/Comb.jpg",
        keywords: ["Personal care"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Hair Care", terms: ["shampoo", "conditioner", "hair", "brush", "comb"]},
          %{label: "Oral Care", terms: ["toothpaste", "toothbrush", "floss", "mouthwash"]},
          %{label: "Body Wash & Soap", terms: ["body wash", "soap", "shower gel", "bar soap"]},
          %{label: "Deodorant", terms: ["deodorant", "antiperspirant"]},
          %{label: "Shaving", terms: ["razor", "shave", "shaving"]},
          %{label: "Feminine Care", terms: ["pad", "tampon", "liner", "feminine"]}
        ],
        api_key: "personal-care"
      },
      %{
        label: "Electronics",
        img: "/images/ribbon-images/i2_card.jpg",
        keywords: ["Electronics"],
        rounded: false,
        fit: nil,
        subcategories: [
          %{label: "Chargers & Cables", terms: ["charger", "cable", "usb", "lightning", "adapter"]},
          %{label: "Headphones", terms: ["headphone", "earbud", "earphone"]},
          %{label: "Batteries", terms: ["battery", "batteries"]},
          %{label: "Phone Accessories", terms: ["phone case", "screen protector", "phone"]}
        ],
        api_key: nil
      },
      %{
        label: "Pet Care",
        img: "/images/ribbon-images/PEtMed_detail.jpg",
        keywords: ["Pet Care", "pet", "pet supply"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Dog Food", terms: ["dog food", "puppy", "dog"]},
          %{label: "Cat Food", terms: ["cat food", "kitten", "cat"]},
          %{label: "Treats", terms: ["treat", "chew", "bone", "dental"]},
          %{label: "Litter", terms: ["litter"]},
          %{label: "Pet Supplies", terms: ["toy", "leash", "bowl", "waste bag", "flea"]}
        ],
        api_key: "pet-supplies"
      },
      %{
        label: "Vitamins",
        img: "/images/ribbon-images/vit5.jpg",
        keywords: ["Vitamins"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Multivitamins", terms: ["multivitamin", "multi-vitamin", "daily vitamin"]},
          %{label: "Vitamin C & D", terms: ["vitamin c", "vitamin d", "zinc", "immune"]},
          %{label: "Supplements", terms: ["omega", "fish oil", "probiotic", "magnesium", "calcium", "iron", "b12", "melatonin", "biotin"]},
          %{label: "Protein", terms: ["protein powder", "whey", "protein"]}
        ],
        api_key: "personal-care"
      },
      %{
        label: "Medicine",
        img: "/images/ribbon-images/Med_detail.jpg",
        keywords: ["Medicine"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Pain Relief", terms: ["pain", "ibuprofen", "acetaminophen", "aspirin", "naproxen"]},
          %{label: "Cold & Flu", terms: ["cold", "flu", "cough", "sinus", "decongestant", "throat"]},
          %{label: "Allergy", terms: ["allergy", "antihistamine", "loratadine", "cetirizine"]},
          %{label: "Digestive", terms: ["antacid", "heartburn", "laxative", "digestive", "stomach"]},
          %{label: "First Aid", terms: ["bandage", "first aid", "antiseptic", "gauze", "ointment"]}
        ],
        api_key: "personal-care"
      },
      %{
        label: "Flower & Plants",
        img: "/images/ribbon-images/Plt2.jpg",
        keywords: ["Flower & Plants"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Bouquets", terms: ["bouquet", "roses", "rose", "tulip", "lily", "carnation", "flower"]},
          %{label: "Potted Plants", terms: ["plant", "succulent", "orchid", "potted"]},
          %{label: "Garden", terms: ["soil", "seed", "fertilizer", "planter", "pot"]}
        ],
        api_key: nil
      },
      %{
        label: "Outdoor",
        img: "/images/ribbon-images/o3_card.jpg",
        keywords: ["Outdoor"],
        rounded: true,
        fit: nil,
        subcategories: [
          %{label: "Grilling", terms: ["charcoal", "grill", "lighter fluid", "propane"]},
          %{label: "Picnic & Party", terms: ["plate", "cup", "cutlery", "cooler", "ice"]},
          %{label: "Bug & Sun", terms: ["bug spray", "insect", "repellent", "sunscreen", "citronella"]}
        ],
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

  @doc """
  Looks up a category by URL key. Tries the label slug first (always unique),
  then falls back to api_key so old links keep working. Several categories
  share an api_key (e.g. "personal-care"), so api_key alone is ambiguous.
  """
  @spec get_category_by_key(String.t()) :: category() | nil
  def get_category_by_key(key) do
    Enum.find(categories(), fn c -> slugify(c.label) == key end) ||
      Enum.find(categories(), fn c -> category_key(c) == key end)
  end

  @doc "URL slug for a category page — unique per category."
  @spec url_key(category()) :: String.t()
  def url_key(%{label: label}), do: slugify(label)

  @doc "Display label for a subcategory (plain string or %{label, terms})."
  def sub_label(%{label: label}), do: label
  def sub_label(label) when is_binary(label), do: label

  @doc """
  Search terms for a selected subcategory: its label plus any extra terms.
  Returns [] when no subcategory is selected.
  """
  @spec subcategory_terms(category(), String.t() | nil) :: [String.t()]
  def subcategory_terms(_category, sub) when sub in [nil, ""], do: []

  def subcategory_terms(category, sub) do
    Enum.find_value(category.subcategories, [sub], fn
      %{label: ^sub, terms: terms} -> [sub | terms]
      _ -> nil
    end)
  end
end
