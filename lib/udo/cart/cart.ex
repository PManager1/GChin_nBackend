defmodule Udo.CartItemEntry do
  @moduledoc """
  In-memory cart item entry used during a LiveView session.

  Replaces the old `CartItem` struct name to avoid collision with the
  Ecto schema `Udo.CartItem` (persisted to `carts`).
  """
  @enforce_keys [:product_id]
  defstruct product_id: "",
            sku: "",
            name: "",
            price: 0.0,
            quantity: 1,
            aisle: "",
            image: "",
            images: [],
            note: "",
            replacements: []
end

defmodule Udo.Cart do
  @moduledoc """
  In-memory cart state for a LiveView session.

  Replaces `cart.svelte.ts` from the SU app. Cart state lives in socket assigns
  during the session. Persistence is handled by calling the AWS Lambda API via
  `Req` (same endpoints as the SU app).

  ## Example

      cart = Udo.Cart.empty_cart()
      cart = Udo.Cart.add_item(cart, %{id: "s1", name: "Walmart"}, %{id: "p1", name: "Milk", price: 3.99})
      Udo.Cart.total_items(cart)  # => 1
      Udo.Cart.total_price(cart)  # => 3.99
  """

  require Logger

  defstruct items: [],
            store_id: "",
            store_name: "",
            store_logo: "",
            brand_id: "",
            brand_name: "",
            is_logged_in: false,
            user_id: "",
            active_store_id: "",
            other_carts: %{},
            loaded: false

  @type cart :: %__MODULE__{
          items: [Udo.CartItemEntry.t()],
          store_id: String.t(),
          store_name: String.t(),
          store_logo: String.t(),
          brand_id: String.t(),
          brand_name: String.t(),
          is_logged_in: boolean(),
          user_id: String.t(),
          active_store_id: String.t(),
          other_carts: %{String.t() => map()},
          loaded: boolean()
        }

  @type store :: %{
          optional(:id) => String.t(),
          optional(:name) => String.t(),
          optional(:logo) => String.t(),
          optional(:image) => String.t()
        }

  @type item :: %{
          optional(:id) => String.t(),
          optional(:productId) => String.t(),
          optional(:name) => String.t(),
          optional(:price) => number(),
          optional(:image) => String.t(),
          optional(:raw_image_url) => String.t(),
          optional(:images) => [String.t()],
          optional(:quantity) => non_neg_integer(),
          optional(:note) => String.t(),
          optional(:replacements) => [map()],
          optional(:sku) => String.t(),
          optional(:aisle) => String.t()
        }

  @doc """
  Returns an empty cart state.
  """
  @spec empty_cart() :: cart
  def empty_cart() do
    %__MODULE__{
      items: [],
      store_id: "",
      store_name: "",
      store_logo: "",
      brand_id: "",
      brand_name: "",
      is_logged_in: false,
      user_id: "",
      active_store_id: "",
      other_carts: %{},
      loaded: false
    }
  end

  @doc """
  Hydrates cart items from the database for a given user and store.

  Normalizes Ecto structs to maps before converting to in-memory cart items.
  Fail-open: returns an empty list on any error.
  """
  @spec hydrate_from_db(binary(), binary()) :: [Udo.CartItemEntry.t()]
  def hydrate_from_db(user_id, store_id) do
    db_items =
      try do
        Udo.CartAPI.fetch_cart_items(user_id, store_id)
        |> Enum.map(&Map.from_struct/1)
      rescue
        e ->
          Logger.error(
            "Cart hydration failed for user #{user_id} store #{store_id}: #{Exception.message(e)}"
          )

          []
      catch
        kind, reason ->
          Logger.error(
            "Cart hydration caught #{kind} for user #{user_id} store #{store_id}: #{inspect(reason)}"
          )

          []
      end

    if db_items != [],
      do: Logger.debug("Successfully hydrated #{length(db_items)} items for store #{store_id}")

    Enum.map(db_items, &from_api_item/1)
  end

  @doc """
  Adds an item to the cart.

  Handles store switching: if the cart already belongs to a different store,
  the previous store's cart is saved to `other_carts` before loading the new one.

  `normalized_product_id` is the already-normalized ID from the card component
  (via `item_id/1`), ensuring the cart lookup matches the card display.
  """
  @spec add_item(cart, store, item) :: cart
  @spec add_item(cart, store, item, String.t()) :: cart
  def add_item(cart, store, item, normalized_product_id) do
    product_id = normalized_product_id

    new_store_id = store[:id] || ""
    switching_store = cart.store_id != "" and new_store_id != "" and cart.store_id != new_store_id

    cart =
      if switching_store do
        if cart.is_logged_in do
          # Save outgoing store's cart to other_carts
          cart =
            if length(cart.items) > 0 do
              %{
                cart
                | other_carts:
                    Map.put(cart.other_carts, cart.store_id, %{
                      brandId: cart.store_id,
                      brandName: cart.store_name,
                      brandLogo: cart.store_logo,
                      items: Enum.map(cart.items, &to_api_item/1)
                    })
              }
            else
              cart
            end

          # Load saved cart for target store
          saved = Map.get(cart.other_carts, new_store_id)
          saved_items = if saved, do: Enum.map(saved.items || [], &from_api_item/1), else: []

          cart
          |> Map.put(:items, saved_items)
          |> Map.put(:store_id, new_store_id)
          |> Map.put(:store_name, saved[:brandName] || store[:name] || "")
          |> Map.put(:store_logo, saved[:brandLogo] || store[:logo] || store[:image] || "")
          |> Map.put(:active_store_id, new_store_id)
          |> Map.update!(:other_carts, &Map.delete(&1, new_store_id))
        else
          # Guest: legacy wipe behavior
          cart
          |> Map.put(:items, [])
          |> Map.put(:store_id, new_store_id)
        end
      else
        if new_store_id == "" and cart.store_name != "" and cart.store_name != store[:name] do
          %{cart | items: []}
          |> Map.put(:store_id, "")
        else
          cart
        end
      end

    # Set store context
    cart =
      if new_store_id != "" and not switching_store do
        cart
        |> Map.put(:store_id, new_store_id)
        |> Map.put(:active_store_id, new_store_id)
      else
        cart
      end

    cart =
      cart
      |> Map.put(:store_name, store[:name] || cart.store_name)
      |> Map.put(:store_logo, store[:logo] || store[:image] || cart.store_logo)

    # Extract image data
    images = item[:images] || []
    images = if is_list(images), do: Enum.take(Enum.filter(images, & &1), 4), else: []
    image = item[:image] || item[:raw_image_url] || (Enum.at(images, 0) || "")

    # Find or create item
    existing = Enum.find(cart.items, fn i -> i.product_id == product_id end)

    cart =
      if existing do
        idx = Enum.find_index(cart.items, fn i -> i.product_id == product_id end)

        updated = %{
          existing
          | quantity: (existing.quantity || 1) + 1,
            note: Map.get(item, :note, existing.note),
            replacements: Map.get(item, :replacements, existing.replacements),
            sku: Map.get(item, :sku, existing.sku),
            aisle: Map.get(item, :aisle, existing.aisle)
        }

        updated = if images != [], do: %{updated | images: images}, else: updated
        updated = if image != "", do: %{updated | image: image}, else: updated
        %{cart | items: List.replace_at(cart.items, idx, updated)}
      else
        raw_price = item[:price] || 0

        parsed_price =
          case raw_price do
            p when is_number(p) ->
              p

            p when is_binary(p) ->
              case Float.parse(p) do
                {f, _} -> f
                :error -> 0.0
              end

            _ ->
              0.0
          end

        raw_qty = item[:quantity] || 1

        parsed_qty =
          case raw_qty do
            q when is_integer(q) ->
              q

            q when is_binary(q) ->
              case Integer.parse(q) do
                {n, _} -> n
                :error -> 1
              end

            _ ->
              1
          end

        new_item = %Udo.CartItemEntry{
          product_id: product_id,
          sku: item[:sku] || "",
          name: item[:name] || "",
          price: parsed_price,
          quantity: parsed_qty,
          aisle: item[:aisle] || "",
          image: image,
          images: images,
          note: Map.get(item, :note, ""),
          replacements: Map.get(item, :replacements, [])
        }

        %{cart | items: cart.items ++ [new_item]}
      end

    cart
  end

  @doc """
  Adds an item to the cart (3-arity: computes normalized product_id from item map).
  """
  @spec add_item(cart, store, item) :: cart
  def add_item(cart, store, item) do
    normalized =
      Map.get(item, :productId) || Map.get(item, "productId") ||
        Map.get(item, :product_id) || Map.get(item, "product_id")

    normalized =
      case normalized do
        "" -> nil
        pid when is_binary(pid) -> pid
        pid when is_integer(pid) -> to_string(pid)
        _ -> nil
      end ||
        (Map.get(item, :id) || Map.get(item, "id"))
        |> case do
          "" ->
            nil

          id when is_binary(id) ->
            if String.match?(id, ~r/\.(jpg|jpeg|png|webp)$/i), do: nil, else: id

          _ ->
            nil
        end ||
        (Map.get(item, :name) || Map.get(item, "name"))
        |> slugify()

    normalized = if normalized == "", do: "unknown", else: normalized
    add_item(cart, store, item, normalized)
  end

  @doc """
  Updates the quantity of a cart item. Removes it if qty <= 0.
  """
  @spec update_quantity(cart, String.t(), non_neg_integer()) :: cart
  def update_quantity(cart, product_id, qty) when qty <= 0 do
    items = Enum.reject(cart.items, fn i -> i.product_id == product_id end)

    cart =
      if items == [] do
        cart
        |> Map.put(:items, [])
        |> Map.put(:store_name, "")
        |> Map.put(:store_id, "")
        |> Map.put(:active_store_id, "")
      else
        %{cart | items: items}
      end

    cart
  end

  def update_quantity(cart, product_id, qty) do
    cart.items
    |> Enum.map(fn
      %{product_id: ^product_id} = item -> %{item | quantity: qty}
      item -> item
    end)
    |> then(&%{cart | items: &1})
  end

  @doc """
  Removes an item from the cart.
  """
  @spec remove_item(cart, String.t()) :: cart
  def remove_item(cart, product_id) do
    items = Enum.reject(cart.items, fn i -> i.product_id == product_id end)

    if items == [] do
      cart
      |> Map.put(:items, [])
      |> Map.put(:store_name, "")
      |> Map.put(:store_id, "")
      |> Map.put(:active_store_id, "")
    else
      %{cart | items: items}
    end
  end

  @doc """
  Clears the active cart.
  """
  @spec clear_cart(cart) :: cart
  def clear_cart(cart) do
    cart
    |> Map.put(:items, [])
    |> Map.put(:store_id, "")
    |> Map.put(:store_name, "")
    |> Map.put(:store_logo, "")
    |> Map.put(:active_store_id, "")
  end

  @doc """
  Hydrates cart from server API items.
  """
  @spec hydrate_cart(cart, [map()]) :: cart
  def hydrate_cart(cart, items) do
    hydrated = Enum.map(items, &from_api_item/1)

    cart
    |> Map.put(:items, hydrated)
    |> Map.put(
      :store_id,
      if(hydrated != [], do: Enum.at(hydrated, 0).product_id, else: cart.store_id)
    )
    |> Map.put(:active_store_id, cart.store_id)
  end

  @doc """
  Sets the active store context.
  """
  @spec set_active_store(cart, store) :: cart
  def set_active_store(cart, store) do
    sid = store[:id] || ""

    if sid == "",
      do: cart,
      else:
        cart
        |> Map.put(:store_name, store[:name] || cart.store_name)
        |> Map.put(:store_logo, store[:logo] || store[:image] || cart.store_logo)
        |> Map.put(:active_store_id, sid)
  end

  @doc """
  Switches the active store cart.
  """
  @spec switch_store_cart(cart, String.t()) :: cart
  def switch_store_cart(cart, brand_id) do
    current_id = cart.store_id

    cart =
      if current_id != "" and current_id != brand_id do
        if cart.items != [] do
          %{
            cart
            | other_carts:
                Map.put(cart.other_carts, current_id, %{
                  brandId: current_id,
                  brandName: cart.store_name,
                  brandLogo: cart.store_logo,
                  items: Enum.map(cart.items, &to_api_item/1)
                })
          }
        else
          cart
        end
      else
        cart
      end

    saved = Map.get(cart.other_carts, brand_id)
    saved_items = if saved, do: Enum.map(saved.items || [], &from_api_item/1), else: []

    cart
    |> Map.put(:store_id, brand_id)
    |> Map.put(:active_store_id, brand_id)
    |> Map.put(:store_name, saved[:brandName] || cart.store_name)
    |> Map.put(:store_logo, saved[:brandLogo] || cart.store_logo)
    |> Map.put(:items, saved_items)
    |> Map.update!(:other_carts, &Map.delete(&1, brand_id))
  end

  @doc """
  Sets a store's cart as active, loading its saved items.
  """
  @spec set_active_store_full(cart, store) :: cart
  def set_active_store_full(cart, store) do
    sid = store[:id] || ""
    if sid == "", do: cart

    if cart.store_id == sid do
      cart
      |> Map.put(:store_name, store[:name] || cart.store_name)
      |> Map.put(:store_logo, store[:logo] || store[:image] || cart.store_logo)
      |> Map.put(:active_store_id, sid)
    else
      current_id = cart.store_id

      cart =
        if current_id != "" do
          if cart.items != [] do
            %{
              cart
              | other_carts:
                  Map.put(cart.other_carts, current_id, %{
                    brandId: current_id,
                    brandName: cart.store_name,
                    brandLogo: cart.store_logo,
                    items: Enum.map(cart.items, &to_api_item/1)
                  })
            }
          else
            cart
          end
        else
          cart
        end

      saved = Map.get(cart.other_carts, sid)
      saved_items = if saved, do: Enum.map(saved.items || [], &from_api_item/1), else: []

      cart
      |> Map.put(:store_id, sid)
      |> Map.put(:active_store_id, sid)
      |> Map.put(:store_name, saved[:brandName] || store[:name] || "")
      |> Map.put(:store_logo, saved[:brandLogo] || store[:logo] || store[:image] || "")
      |> Map.put(:items, saved_items)
      |> Map.update!(:other_carts, &Map.delete(&1, sid))
    end
  end

  @doc """
  Sets replacements for a cart item.
  """
  @spec set_replacements(cart, String.t(), [map()]) :: cart
  def set_replacements(cart, product_id, replacements) do
    cart.items
    |> Enum.map(fn
      %{product_id: ^product_id} = item -> %{item | replacements: replacements}
      item -> item
    end)
    |> then(&%{cart | items: &1})
  end

  @doc """
  Removes a replacement option from a cart item.
  """
  @spec remove_replacement(cart, String.t(), String.t()) :: cart
  def remove_replacement(cart, product_id, rep_id) do
    cart.items
    |> Enum.map(fn
      %{product_id: ^product_id, replacements: reps} = item ->
        %{item | replacements: Enum.filter(reps, &(Map.get(&1, :id, "") != rep_id))}

      item ->
        item
    end)
    |> then(&%{cart | items: &1})
  end

  @doc """
  Clears a specific store's cart (active or not).
  """
  @spec clear_store_cart(cart, String.t()) :: cart
  def clear_store_cart(cart, brand_id) do
    if brand_id == cart.store_id do
      cart
      |> put_in([:items], [])
      |> put_in([:store_name], "")
      |> put_in([:store_id], "")
      |> put_in([:active_store_id], "")
    else
      Map.update!(cart, :other_carts, &Map.delete(&1, brand_id))
    end
  end

  @doc """
  Total number of items in the active cart.
  """
  @spec total_items(cart) :: non_neg_integer()
  def total_items(cart) do
    Enum.reduce(cart.items, 0, fn item, sum -> sum + (item.quantity || 1) end)
  end

  @doc """
  Total price of all items in the active cart.
  """
  @spec total_price(cart) :: float()
  def total_price(%__MODULE__{items: items}) do
    Enum.reduce(items, 0.0, fn item, sum ->
      price = parse_price(item.price)
      qty = if is_integer(item.quantity), do: item.quantity, else: 1
      sum + price * qty
    end)
  end

  defp parse_price(price) when is_number(price), do: price

  defp parse_price(price) when is_binary(price) do
    case Float.parse(price) do
      {float, _} -> float
      :error -> 0.0
    end
  end

  defp parse_price(_), do: 0.0

  @doc """
  Returns the quantity of a specific item in the cart, or 0 if not present.
  """
  @spec item_quantity(cart, String.t()) :: non_neg_integer()
  def item_quantity(cart, product_id) do
    normalized_target = to_string(product_id)

    case Enum.find(cart.items, fn i ->
           to_string(i.product_id) == normalized_target
         end) do
      nil ->
        0

      %{quantity: q} when is_integer(q) ->
        q

      %{quantity: q} when is_binary(q) ->
        case Integer.parse(q) do
          {n, _} -> n
          :error -> 0
        end

      _ ->
        0
    end
  end

  @doc """
  Increments the quantity of a cart item by 1. Adds the item if not present.
  """
  @spec increment_item(cart, String.t()) :: cart
  def increment_item(cart, product_id) do
    case Enum.find(cart.items, fn i -> i.product_id == product_id end) do
      nil ->
        # Item not in cart - this shouldn't normally happen, but handle gracefully
        cart

      %{quantity: qty} = _item ->
        update_quantity(cart, product_id, qty + 1)
    end
  end

  @doc """
  Decrements the quantity of a cart item by 1. Removes if qty <= 0.
  """
  @spec decrement_item(cart, String.t()) :: cart
  def decrement_item(cart, product_id) do
    case Enum.find(cart.items, fn i -> i.product_id == product_id end) do
      nil ->
        cart

      %{quantity: qty} = _item ->
        update_quantity(cart, product_id, qty - 1)
    end
  end

  @doc """
  Extracts up to 4 distinct image URLs from a grocery menu item.
  """
  @spec extract_images(item) :: [String.t()]
  def extract_images(item) do
    urls =
      if is_list(item[:images]) do
        Enum.filter(item[:images], & &1)
        |> Enum.uniq()
        |> Enum.take(4)
      else
        []
      end

    if item[:raw_image_url] && item[:raw_image_url] not in urls do
      urls ++ [item[:raw_image_url]]
    else
      urls
    end
    |> Enum.take(4)
  end

  @doc """
  Converts an in-memory cart item to the backend API shape.
  """

  @spec to_api_item(Udo.CartItemEntry.t()) :: map()
  def to_api_item(%Udo.CartItemEntry{} = item) do
    # Ensure replacements is a map instead of a list to satisfy Ecto's :map type constraint
    replacements_map =
      case item.replacements do
        map when is_map(map) -> map
        _ -> %{}
      end

    %{
      productId: resolve_product_id(item),
      sku: item.sku,
      name: item.name,
      price: item.price,
      quantity: item.quantity,
      aisle: item.aisle,
      image: item.image,
      images: item.images,
      note: item.note,
      replacements: replacements_map
    }
  end

  defp resolve_product_id(item) do
    cond do
      is_binary(item.product_id) and item.product_id != "" ->
        item.product_id

      is_binary(item.id) and item.id != "" ->
        item.id

      is_binary(item.name) and item.name != "" ->
        String.downcase(item.name)
        |> String.replace(~r/[^\w\s-]/u, "")
        |> String.replace(~r/\s+/, "-")

      true ->
        Ecto.UUID.generate()
    end
  end

  @doc """
  Converts a backend API item into the in-memory shape.
  """
  # @spec from_api_item(map()) :: Udo.CartItem.t()
  @spec from_api_item(map() | Udo.CartItem.t()) :: Udo.CartItemEntry.t()

  def from_api_item(%Udo.CartItem{} = item) do
    from_api_item(Map.from_struct(item))
  end

  def from_api_item(%{} = item) do
    images =
      if is_list(item[:images]) do
        item[:images]
        |> Enum.filter(& &1)
        |> Enum.take(4)
      else
        []
      end

    raw_price = item[:pricePaid] || item[:price] || 0

    parsed_price =
      case raw_price do
        p when is_number(p) ->
          p

        p when is_binary(p) ->
          case Float.parse(p) do
            {f, _} -> f
            :error -> 0.0
          end

        _ ->
          0.0
      end

    raw_qty = item[:quantity] || 1

    parsed_qty =
      case raw_qty do
        q when is_integer(q) ->
          q

        q when is_binary(q) ->
          case Integer.parse(q) do
            {n, _} -> n
            :error -> 1
          end

        _ ->
          1
      end

    raw_pid = item[:productId] || item[:id]

    pid =
      case raw_pid do
        "" -> nil
        id when is_binary(id) -> id
        id -> to_string(id)
      end

    pid = if pid == "", do: nil, else: pid
    pid = pid || slugify(item[:name] || item[:nameSnapshot] || "")
    pid = if pid == "", do: "unknown", else: pid

    %Udo.CartItemEntry{
      product_id: pid,
      sku: item[:sku] || "",
      name: item[:name] || item[:nameSnapshot] || "",
      price: parsed_price,
      quantity: parsed_qty,
      aisle: item[:aisle] || "",
      image: item[:image] || item[:raw_image_url] || (Enum.at(images, 0) || ""),
      images: images,
      note: item[:note] || "",
      replacements: item[:replacements] || []
    }
  end

  defp slugify(name) when is_binary(name) and name != "" do
    name
    |> String.downcase()
    |> String.replace(~r/\s+/, "-")
    |> String.replace(~r/[^a-z0-9-]/, "")
  end

  defp slugify(_), do: "unknown"
end
