defmodule Udo.Carts do
  @moduledoc """
  Multi-store cart business logic. Pure Ecto/Repo, no LiveView/UI
  knowledge — this same module backs the web app and the mobile REST API.
  """

  import Ecto.Query
  alias Udo.Repo
  alias Udo.Carts.{Cart, CartItem}


  def count_for_brand(user_id, nil), do: total_count(user_id)
  def count_for_brand(user_id, brand_id) do
    case get_cart(user_id, brand_id) do
      nil -> 0
      cart -> calculate_summary(cart).item_count
    end
  end





  def clear_cart(user_id, brand_id) do
  case get_cart(user_id, brand_id) do
    nil ->
      {:ok, nil}

    cart ->
      Repo.delete_all(from i in CartItem, where: i.cart_id == ^cart.id)
      |> broadcast_change(user_id, brand_id)
  end
end


  @doc "Deterministic product identity: real id if present, else SHA256 fallback."
  def product_key(%{"id" => id}) when is_binary(id) and id != "", do: id
  def product_key(%{id: id}) when is_binary(id) and id != "", do: id
  def product_key(item) do
    brand_id = fetch(item, :brand_id)
    name = fetch(item, :name)
    description = fetch(item, :description)

    :crypto.hash(:sha256, brand_id <> "|" <> name <> "|" <> description)
    |> Base.encode16(case: :lower)
  end

  defp fetch(item, key), do: Map.get(item, key) || Map.get(item, to_string(key)) || ""

  @doc "Fetches (or lazily creates) a user's cart for a given brand."
  def get_or_create_cart(user_id, brand_id, brand_name \\ nil, brand_logo_url \\ nil) do
    case Repo.get_by(Cart, user_id: user_id, brand_id: brand_id) do
      nil ->
        %Cart{}
        |> Cart.changeset(%{
          user_id: user_id,
          brand_id: brand_id,
          brand_name: brand_name,
          brand_logo_url: brand_logo_url
        })
        |> Repo.insert!()

      cart -> cart
    end
  end

  @doc """
  Adds one unit of a product (or increments if already present).
  product_attrs should include brand_id, name, description, price,
  image_url, and brand_name/brand_logo_url (used only if the cart
  doesn't exist yet).
  """


  def add_item(user_id, brand_id, product_attrs) do
    cart = get_or_create_cart(user_id, brand_id, fetch(product_attrs, :brand_name), fetch(product_attrs, :brand_logo_url))
    key = product_key(product_attrs)

    case Repo.get_by(CartItem, cart_id: cart.id, product_key: key) do
      nil ->
        %CartItem{}
        |> CartItem.changeset(%{
          cart_id: cart.id,
          product_key: key,
          product_id: Map.get(product_attrs, :product_id) || Map.get(product_attrs, "product_id"),
          name: fetch(product_attrs, :name),
          description: fetch(product_attrs, :description),
          price: fetch(product_attrs, :price),
          image_url: fetch(product_attrs, :image_url),
          quantity: 1
        })
        |> Repo.insert()

      item ->
        item |> CartItem.changeset(%{quantity: item.quantity + 1}) |> Repo.update()
    end
    |> broadcast_change(user_id, brand_id)
  end




  def set_quantity(user_id, brand_id, product_key, quantity) do
    with %Cart{} = cart <- Repo.get_by(Cart, user_id: user_id, brand_id: brand_id),
        %CartItem{} = item <- Repo.get_by(CartItem, cart_id: cart.id, product_key: product_key) do
      if quantity <= 0 do
        Repo.delete(item)
      else
        item |> CartItem.changeset(%{quantity: quantity}) |> Repo.update()
      end
      |> broadcast_change(user_id, brand_id)
    else
      nil -> {:error, :not_found}
    end
  end

  @doc "Cart with items preloaded, or nil."
  # def get_cart(user_id, brand_id) do
  #   Cart
  #   |> where([c], c.user_id == ^user_id and c.brand_id == ^brand_id)
  #   |> preload(:items)
  #   |> Repo.one()
  # end

  def get_cart(user_id, brand_id) do
    Cart
      |> where([c], c.user_id == ^user_id and c.brand_id == ^brand_id)
      |> preload(items: ^from(i in CartItem, order_by: [asc: i.inserted_at]))
      |> Repo.one()
    end

  @doc "Every non-empty cart, most-recently-updated first — for the drawer footer."
  def list_active_carts(user_id) do
    Cart
    |> where([c], c.user_id == ^user_id)
    |> join(:inner, [c], i in CartItem, on: i.cart_id == c.id)
    |> group_by([c], c.id)
    |> having([c, i], sum(i.quantity) > 0)
    |> order_by([c], desc: c.updated_at)
    |> select([c, i], %{
      id: c.id, brand_id: c.brand_id, brand_name: c.brand_name,
      brand_logo_url: c.brand_logo_url, item_count: sum(i.quantity)
    })
    |> Repo.all()
  end

  @doc "Sum of quantities across ALL of a user's active carts — the header badge."
  def total_count(user_id) do
    list_active_carts(user_id) |> Enum.reduce(0, &(&1.item_count + &2))
  end

  @doc """
Calculates item count, subtotal, delivery fee, and grand total for a cart.
"""
def calculate_summary(nil), do: %{item_count: 0, subtotal: Decimal.new("0.00"), delivery_fee: Decimal.new("0.00"), total: Decimal.new("0.00")}

def calculate_summary(%{items: items}) when is_list(items) do
  item_count = Enum.reduce(items, 0, fn item, acc -> acc + item.quantity end)

    subtotal =
      Enum.reduce(items, Decimal.new("0.00"), fn item, acc ->
        price = Decimal.new("#{item.price}")
        qty = Decimal.new("#{item.quantity}")
        Decimal.add(acc, Decimal.mult(price, qty))
      end)

    # Flat delivery fee ($5.00) when items are present
    delivery_fee = if item_count > 0, do: Decimal.new("5.00"), else: Decimal.new("0.00")
    total = Decimal.add(subtotal, delivery_fee)

    %{
      item_count: item_count,
      subtotal: subtotal,
      delivery_fee: delivery_fee,
      total: total
    }
  end



  @doc "Subscribe the caller to cart changes for this user (web pages, channels)."
  def subscribe(user_id), do: Phoenix.PubSub.subscribe(Udo.PubSub, "cart:#{user_id}")

  # Announce a change only if the database write succeeded.
  # Returns the original result so callers get the same value as before.
  defp broadcast_change(result, user_id, brand_id) do
    case result do
      {:ok, _} -> notify(user_id, brand_id)
      {count, _} when is_integer(count) -> notify(user_id, brand_id)   # delete_all
      _ -> :ok
    end

    result
  end

  @doc "Tells the user's open pages that their cart for this store changed."
  def notify(user_id, brand_id) do
    Phoenix.PubSub.broadcast(Udo.PubSub, "cart:#{user_id}", {:cart_updated, brand_id})
  end


end
