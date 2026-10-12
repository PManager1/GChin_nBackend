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
      cart -> Enum.reduce(cart.items, 0, &(&1.quantity + &2))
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


  @doc """
  A cart line's identity: the catalog `product_id` when there is one, else a hash of
  brand, name and description (lines from before product ids were kept). Menus reuse
  a name in several sections at different prices, so the name alone can't be the key.
  """
  def product_key(item) do
    case to_string(fetch(item, :product_id)) do
      "" ->
        brand_id = fetch(item, :brand_id)
        name = fetch(item, :name)
        description = fetch(item, :description)

        :crypto.hash(:sha256, brand_id <> "|" <> name <> "|" <> description)
        |> Base.encode16(case: :lower)

      product_id ->
        product_id
    end
  end

  defp fetch(item, key), do: Map.get(item, key) || Map.get(item, to_string(key)) || ""

  @doc "Fetches (or lazily creates) a user's cart for a given brand."
  def get_or_create_cart(user_id, brand_id, brand_name \\ nil, brand_logo_url \\ nil) do
    case Repo.get_by(Cart, user_id: user_id, brand_id: brand_id) do
      nil ->
        # Two requests creating the same cart: the unique index keeps one, both get it.
        %Cart{}
        |> Cart.changeset(%{
          user_id: user_id,
          brand_id: brand_id,
          brand_name: brand_name,
          brand_logo_url: brand_logo_url
        })
        |> Repo.insert!(on_conflict: :nothing, conflict_target: [:user_id, :brand_id])

        Repo.get_by!(Cart, user_id: user_id, brand_id: brand_id)

      cart -> cart
    end
  end

  @doc """
  Writes lines into a cart in one go (reorder). Call it inside a transaction that
  holds the cart row lock. `:replace` empties the cart first; `:merge` adds each
  quantity to a line with the same key, at today's price. Keys are the same as
  `add_item/3` makes from a store page (the product id), so merged lines meet the ones already there.

  `lines`: `%{product_id, name, description, price, image_url, quantity}`.
  """
  def put_items(%Cart{} = cart, lines, mode) when mode in [:replace, :merge] do
    if mode == :replace, do: Repo.delete_all(from i in CartItem, where: i.cart_id == ^cart.id)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Enum.each(lines, fn line ->
      key = product_key(%{product_id: line.product_id, brand_id: cart.brand_id, name: line.name, description: line.description || ""})

      %CartItem{}
      |> CartItem.changeset(%{
        cart_id: cart.id,
        product_key: key,
        product_id: line.product_id,
        name: line.name,
        description: line.description || "",
        price: line.price,
        image_url: line.image_url || "",
        quantity: line.quantity
      })
      |> Repo.insert!(
        on_conflict: [inc: [quantity: line.quantity], set: [price: line.price, updated_at: now]],
        conflict_target: [:cart_id, :product_key]
      )
    end)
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




  @max_quantity 99
  @max_lines 200

  @doc "Largest quantity one cart line may hold."
  def max_quantity, do: @max_quantity

  @doc """
  Sets a catalog product's line to exactly `qty` (0 removes it): the apps send
  absolute quantities, so a repeated or late request can't add extra units.
  `row` is the product as `Udo.Products.cart_rows/2` returns it; the line takes its
  name and today's price. One write at a time per cart (row lock).
  Errors: `:too_many_lines`.
  """
  def set_line(user_id, brand, row, qty) when is_integer(qty) and qty <= @max_quantity do
    Repo.transaction(fn ->
      cart = locked_cart(user_id, brand)
      key = row.product_id

      case Enum.find(cart.items, &(&1.product_key == key)) do
        nil when qty <= 0 -> :ok
        %CartItem{} = item when qty <= 0 -> Repo.delete!(item)
        %CartItem{} = item -> item |> CartItem.changeset(%{quantity: qty, price: row.price}) |> Repo.update!()
        nil -> insert_line!(cart, row, qty)
      end

      cart.id
    end)
    |> broadcast_change(user_id, brand.id)
  end

  @doc """
  Sign-in merge: lines from a phone's local cart join the server cart. A product
  already on the server keeps the server's quantity (signing in never changes what
  someone was about to order); new products are added with the phone's quantity.
  `lines` are `[{row, qty}]`, one per product. Errors: `:too_many_lines`.
  """
  def merge_lines(user_id, brand, lines) do
    Repo.transaction(fn ->
      cart = locked_cart(user_id, brand)
      have = MapSet.new(cart.items, & &1.product_key)
      new = Enum.reject(lines, fn {row, qty} -> qty <= 0 or MapSet.member?(have, row.product_id) end)
      Enum.each(new, fn {row, qty} -> insert_line!(cart, row, min(qty, @max_quantity), length(cart.items) + length(new)) end)
      cart.id
    end)
    |> broadcast_change(user_id, brand.id)
  end

  defp locked_cart(user_id, brand) do
    %Cart{id: id} = get_or_create_cart(user_id, brand.id, brand.name, brand.logo_url)
    Repo.one!(from c in Cart, where: c.id == ^id, lock: "FOR UPDATE", preload: :items)
  end

  defp insert_line!(cart, row, qty, lines_after \\ nil) do
    if (lines_after || length(cart.items) + 1) > @max_lines, do: Repo.rollback(:too_many_lines)

    %CartItem{}
    |> CartItem.changeset(%{
      cart_id: cart.id,
      product_key: row.product_id,
      product_id: row.product_id,
      name: row.name,
      description: row.description || "",
      price: row.price,
      image_url: row.image_url || "",
      quantity: qty
    })
    |> Repo.insert!()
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

  @doc "The user's cart with this id (items preloaded), or nil: never another user's cart."
  def get_user_cart(user_id, cart_id) do
    case Ecto.UUID.cast(cart_id) do
      {:ok, id} ->
        Cart
        |> where([c], c.id == ^id and c.user_id == ^user_id)
        |> preload(items: ^from(i in CartItem, order_by: [asc: i.inserted_at]))
        |> Repo.one()

      :error ->
        nil
    end
  end

  @doc """
  Checks cart lines against the store's catalog today: `{priced, unavailable}`.
  `priced` is `[{item, row}]` with the catalog row to price it from. A line without
  a product id (added before ids were kept) matches by name when exactly one
  available product has it; otherwise it counts as unavailable.
  """
  def check_lines(brand_id, items) do
    rows = Udo.Products.cart_rows(brand_id, Enum.map(items, & &1.product_id))

    {priced, unavailable} =
      Enum.reduce(items, {[], []}, fn item, {priced, unavailable} ->
        row =
          case item.product_id do
            id when id in [nil, ""] ->
              case Udo.Products.by_name(brand_id, item.name) do
                [row] -> row
                _ -> nil
              end

            id ->
              Map.get(rows, id)
          end

        if row, do: {[{item, row} | priced], unavailable}, else: {priced, [item | unavailable]}
      end)

    {Enum.reverse(priced), Enum.reverse(unavailable)}
  end

  @doc "Ids of the cart's lines that can't be ordered today (greyed in the drawer and checkout)."
  def unavailable_ids(nil), do: MapSet.new()

  def unavailable_ids(%{brand_id: brand_id, items: items}) do
    {_priced, unavailable} = check_lines(brand_id, items)
    MapSet.new(unavailable, & &1.id)
  end

  @doc """
  Saves what `check_lines/2` found on the cart rows: today's catalog price, and the
  product id of a line matched by name, so it's looked up by id from now on.
  """
  def refresh_lines(user_id, brand_id, priced) do
    changed =
      for {item, row} <- priced,
          item.product_id in [nil, ""] or not Decimal.equal?(item.price || 0, row.price) do
        Repo.update_all(from(i in CartItem, where: i.id == ^item.id), set: [product_id: row.product_id, price: row.price])
      end

    if changed != [], do: notify(user_id, brand_id)
    :ok
  end

  @doc """
  Order lines (`Udo.Picking.Items.new_line/2`) for cart lines, the same for web and
  app checkouts. `priced` is `[{item, row}]`; a nil row keeps the line's own price.
  """
  def order_lines(priced) do
    lines =
      Enum.map(priced, fn {item, row} ->
        %{
          "product_id" => (row && row.product_id) || Map.get(item, :product_id),
          "name" => Map.get(item, :name) || "Item",
          "price" => (row && row.price) || Map.get(item, :price) || 0,
          "qty" => Map.get(item, :quantity) || 1,
          "image_url" => Map.get(item, :image_url) || "",
          "note" => "",
          "description" => Map.get(item, :description) || ""
        }
      end)

    info = Udo.Products.line_info(Enum.map(lines, & &1["product_id"]))
    Enum.map(lines, &Udo.Picking.Items.new_line(&1, Map.get(info, &1["product_id"], %{})))
  end

  @doc """
  Fingerprint of exactly what was priced: each line's id, quantity and unit price.
  Kept on the card hold; the order is placed only if the cart still matches it.
  """
  def cart_sig(priced) do
    priced
    |> Enum.map(fn {item, row} -> "#{item.id}:#{item.quantity}:#{Udo.Money.to_string(row.price)}" end)
    |> Enum.sort()
    |> Enum.join(";")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  @doc "Every non-empty cart, most-recently-updated first — for the drawer footer and the apps (`server_cart`)."
  def list_active_carts(user_id) do
    Cart
    |> where([c], c.user_id == ^user_id)
    |> join(:inner, [c], i in CartItem, on: i.cart_id == c.id)
    |> join(:left, [c], b in Udo.Brands.Brand, on: b.id == c.brand_id)
    |> group_by([c, _i, b], [c.id, b.brand_type])
    |> having([c, i], sum(i.quantity) > 0)
    |> order_by([c], desc: c.updated_at)
    |> select([c, i, b], %{
      id: c.id, brand_id: c.brand_id, brand_name: c.brand_name,
      brand_logo_url: c.brand_logo_url, item_count: sum(i.quantity), brand_type: b.brand_type
    })
    |> Repo.all()
    # Whether the apps keep this store's cart on the server (restaurants: on the phone).
    |> Enum.map(fn cart -> cart |> Map.put(:server_cart, Udo.Brands.server_cart?(cart.brand_type)) |> Map.delete(:brand_type) end)
  end

  @doc "Sum of quantities across ALL of a user's active carts — the header badge."
  def total_count(user_id) do
    list_active_carts(user_id) |> Enum.reduce(0, &(&1.item_count + &2))
  end

  @doc """
  Item count, subtotal and the server's fees (`Udo.Payments.Checkout.fees/2`), so the
  drawer, checkout and the apps all show the same total. Delivery is an estimate here:
  the cart doesn't know pickup vs delivery or the miles; checkout passes the real ones.

  No tax: it comes from Stripe at checkout ("Tax calculated at checkout"), so `tax` is nil
  and `total` is before tax. Never a guessed number.
  """
  def calculate_summary(cart, opts \\ [])

  def calculate_summary(nil, opts), do: calculate_summary(%{items: []}, opts)

  def calculate_summary(%{items: items} = cart, opts) when is_list(items) do
    item_count = Enum.reduce(items, 0, fn item, acc -> acc + item.quantity end)
    subtotal = items |> Enum.map(&Udo.Money.mult(&1.price, &1.quantity)) |> Udo.Money.sum()
    opts = opts |> Keyword.put(:item_count, item_count) |> Keyword.put_new(:brand_id, Map.get(cart, :brand_id))
    fees = Udo.Payments.Checkout.fees(subtotal, opts)

    %{
      item_count: item_count,
      subtotal: subtotal,
      delivery_fee: fees.delivery_fee,
      service_fee: fees.service_fee,
      tax: nil,
      total: Udo.Money.sum([subtotal, fees.delivery_fee, fees.service_fee])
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
