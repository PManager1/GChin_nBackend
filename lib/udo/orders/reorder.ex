defmodule Udo.Orders.Reorder do
  @moduledoc """
  "Order again": a past order rebuilt as a cart with today's catalog. The rules
  live only here, so the web and both apps reorder the same way.

    * Only finished orders (completed or cancelled), from grocery stores. Food
      stores are left out for now: their lines carry menu options the server has
      no catalog for, so a reorder would come back mostly empty.
    * The store must be active, take online orders and have an active location.
      Opening hours aren't checked (`BrandLocation.hours` is free-form); checkout
      decides that.
    * Removed lines are left out. A replaced line orders the original product
      again when it's back, else the replacement the customer approved.
    * Lines are matched by product id; failing that, by exact name in the same
      store, but only when exactly one product has that name.
    * Lines with options are skipped (no option catalog to price them).
    * Everything uses today's name, price and image; changed prices are reported.

  `build/2` only reads (the apps fill their own cart); `into_cart/3` also writes
  the user's saved cart for that store (web).
  """

  import Ecto.Query

  alias Udo.{Brands, Carts, Money, Orders, Repo}
  alias Udo.Brands.{Brand, BrandLocation, BrandProduct}
  alias Udo.Carts.Cart
  alias Udo.Orders.{Order, Status}
  alias Udo.Picking.Items
  alias Udo.Products.Product

  @type error :: :not_found | :not_reorderable | :store_unavailable | :nothing_available

  @doc """
  The order as cart lines: `{:ok, result}` with `lines` and what had to change
  (`skipped`, `repriced`, `substituted`, `matched_by_name`), or `{:error, reason}`.
  Someone else's order is `:not_found`, the same as a missing one.
  """
  @spec build(map(), String.t()) :: {:ok, map()} | {:error, error()}
  def build(user, order_id) do
    with %Order{} = order <- Orders.get_user_order(user.id, order_id) || {:error, :not_found},
         brand = order.brand_id && Repo.get(Brand, order.brand_id),
         :ok <- check_order(order, brand),
         :ok <- check_store(brand) do
      order |> rebuild(brand) |> nothing_left?()
    end
  end

  @doc """
  `build/2`, then writes the lines into the user's cart for that store.
  `mode`: `:check` stops with `{:error, {:cart_not_empty, item_count}}` if that
  cart has items; `:replace` empties it first; `:merge` adds to it.
  """
  def into_cart(user, order_id, mode) when mode in [:check, :replace, :merge] do
    with {:ok, result} <- build(user, order_id),
         {:ok, _cart} <- write_cart(user, result, mode) do
      Carts.notify(user.id, result.brand_id)
      {:ok, result}
    end
  end

  @doc "Whether the button shows: a finished grocery order with at least one line it can rebuild."
  def reorderable?(%Order{} = order, brand_type) do
    Status.terminal?(order.status) and not Brands.food_store?(brand_type) and
      Enum.any?(order.items_snapshot || [], &(not has_options?(&1) and &1["pick_status"] != "removed"))
  end

  @doc "`reorderable?/2` for a page of orders, with one brand query: a MapSet of order ids."
  def reorderable_ids(orders) do
    brand_ids = orders |> Enum.map(& &1.brand_id) |> Enum.uniq()
    types = Repo.all(from b in Brand, where: b.id in ^brand_ids, select: {b.id, b.brand_type}) |> Map.new()

    for order <- orders, Map.has_key?(types, order.brand_id), reorderable?(order, types[order.brand_id]),
        into: MapSet.new(),
        do: order.id
  end

  @doc "What changed, as sentences for the customer (web flash, app snackbars)."
  def summary_text(result) do
    [
      names_sentence(result.skipped, "unavailable", "is no longer available", "are no longer available"),
      names_sentence(result.skipped, "ambiguous", "couldn't be matched exactly; add it from the store",
        "couldn't be matched exactly; add them from the store"),
      options_sentence(Enum.count(result.skipped, &(&1.reason == "has_options"))),
      repriced_sentence(length(result.repriced))
      | Enum.map(result.substituted, &"We added #{&1.substitute_name} because #{&1.name} is out of stock.") ++
          Enum.map(result.matched_by_name, &"We matched #{&1.name} by name; please check it.")
    ]
    |> Enum.reject(&is_nil/1)
  end

  @doc "The customer-facing message for a refusal."
  def error_text(:not_found), do: "We couldn't find that order."
  def error_text(:not_reorderable), do: "This order can't be ordered again yet."
  def error_text(:store_unavailable), do: "This store isn't taking orders right now."
  def error_text(:nothing_available), do: "None of the items from this order are available right now."
  def error_text(_), do: "We couldn't add this order to your cart. Please try again."

  # MARK: checks

  defp check_order(order, brand) do
    cond do
      not Status.terminal?(order.status) -> {:error, :not_reorderable}
      brand && Brands.food_store?(brand.brand_type) -> {:error, :not_reorderable}
      true -> :ok
    end
  end

  defp check_store(%Brand{is_active: true, accept_online_orders: true} = brand) do
    if Repo.exists?(from l in BrandLocation, where: l.brand_id == ^brand.id and l.is_active == true),
      do: :ok,
      else: {:error, :store_unavailable}
  end

  defp check_store(_brand), do: {:error, :store_unavailable}

  # MARK: rebuilding lines

  defp rebuild(order, brand) do
    lines = order.items_snapshot |> Items.normalize_all() |> Enum.reject(&(&1["pick_status"] == "removed"))
    {with_options, plain} = Enum.split_with(lines, &has_options?/1)
    catalog = catalog(order.brand_id, Enum.flat_map(plain, &line_ids/1))

    resolved = Enum.map(plain, &resolve(&1, catalog, order.brand_id))

    %{
      order: order,
      brand_id: order.brand_id,
      brand_name: brand.name || order.brand_name,
      brand_logo_url: brand.logo_url || order.brand_logo_url,
      lines: resolved |> Enum.flat_map(&List.wrap(&1[:line])) |> merge_same_product(),
      skipped:
        Enum.flat_map(resolved, &List.wrap(&1[:skipped])) ++
          Enum.map(with_options, &%{name: &1["name"], reason: "has_options"}),
      repriced: Enum.flat_map(resolved, &List.wrap(&1[:repriced])),
      substituted: Enum.flat_map(resolved, &List.wrap(&1[:substituted])),
      matched_by_name: Enum.flat_map(resolved, &List.wrap(&1[:matched_by_name]))
    }
  end

  defp nothing_left?(%{lines: []}), do: {:error, :nothing_available}
  defp nothing_left?(result), do: {:ok, result}

  defp has_options?(line) do
    case line["options"] do
      options when is_list(options) -> options != []
      options when is_map(options) -> map_size(options) > 0
      _ -> false
    end
  end

  # Web lines carry the catalog product id; app lines may carry the store product id.
  defp line_ids(line) do
    substitute = if line["pick_status"] == "replaced", do: get_in(line, ["substitute", "product_id"])
    Enum.reject([line["product_id"], line["item_id"], substitute], &(&1 in [nil, ""]))
  end

  defp resolve(line, catalog, brand_id) do
    original = find(catalog, line["product_id"]) || find(catalog, line["item_id"])
    substitute = if line["pick_status"] == "replaced", do: find(catalog, get_in(line, ["substitute", "product_id"]))

    cond do
      original ->
        %{line: cart_line(original, line)} |> with_repriced(original, line)

      substitute ->
        %{line: cart_line(substitute, line), substituted: %{name: line["name"], substitute_name: substitute.name}}

      true ->
        case by_name(brand_id, line["name"]) do
          [row] -> %{line: cart_line(row, line), matched_by_name: %{name: line["name"], matched_name: row.name}}
          [] -> %{skipped: %{name: line["name"], reason: "unavailable"}}
          _ -> %{skipped: %{name: line["name"], reason: "ambiguous"}}
        end
    end
  end

  defp find(_catalog, id) when id in [nil, ""], do: nil
  defp find(catalog, id), do: Map.get(catalog, to_string(id))

  defp with_repriced(result, row, line) do
    old = Money.new(line["unit_price"] || line["price"])

    if Decimal.equal?(old, row.price),
      do: result,
      else: Map.put(result, :repriced, %{name: row.name, old_price: Money.to_string(old), new_price: Money.to_string(row.price)})
  end

  defp cart_line(row, line) do
    %{
      product_id: row.product_id,
      store_product_id: row.store_product_id,
      name: row.name,
      description: row.description,
      price: row.price,
      image_url: row.image_url,
      sold_by_weight: row.sold_by_weight == true,
      unit: row.unit,
      # What was asked for, not what was picked (a weighed line asks in lb).
      quantity: max(line["qty"] || 1, 1)
    }
  end

  # Two old lines for the same product become one cart line.
  defp merge_same_product(lines) do
    lines
    |> Enum.group_by(& &1.product_id)
    |> Enum.map(fn {_id, [first | _] = same} -> %{first | quantity: same |> Enum.map(& &1.quantity) |> Enum.sum()} end)
    |> Enum.sort_by(& &1.name)
  end

  # MARK: catalog

  defp available(brand_id) do
    from bp in BrandProduct,
      join: p in Product,
      on: p.id == bp.product_id,
      where: bp.brand_id == ^brand_id and bp.is_available == true and is_nil(p.discontinued_at),
      select: %{
        product_id: p.id,
        store_product_id: bp.id,
        name: p.name,
        description: p.description,
        price: bp.price,
        image_url: p.image_url,
        sold_by_weight: p.sold_by_weight,
        unit: p.unit_of_measure
      }
  end

  # Available products by both ids, so a line can name either.
  defp catalog(_brand_id, []), do: %{}

  defp catalog(brand_id, ids) do
    ids = ids |> Enum.map(&to_string/1) |> Enum.uniq()

    brand_id
    |> available()
    |> where([bp, p], p.id in ^ids or bp.id in ^ids)
    |> Repo.all()
    |> Enum.flat_map(&[{&1.product_id, &1}, {&1.store_product_id, &1}])
    |> Map.new()
  end

  defp by_name(_brand_id, name) when name in [nil, ""], do: []

  defp by_name(brand_id, name) do
    brand_id
    |> available()
    |> where([_bp, p], fragment("lower(?)", p.name) == ^String.downcase(String.trim(name)))
    |> limit(2)
    |> Repo.all()
  end

  # MARK: writing the cart

  defp write_cart(user, result, mode) do
    Repo.transaction(fn ->
      %Cart{id: id} = Carts.get_or_create_cart(user.id, result.brand_id, result.brand_name, result.brand_logo_url)
      # One reorder at a time per cart: a double-click or a second tab waits here.
      cart = Repo.one!(from c in Cart, where: c.id == ^id, lock: "FOR UPDATE", preload: :items)
      count = cart.items |> Enum.map(& &1.quantity) |> Enum.sum()

      cond do
        mode == :check and count > 0 -> Repo.rollback({:cart_not_empty, count})
        mode == :merge -> Carts.put_items(cart, result.lines, :merge)
        true -> Carts.put_items(cart, result.lines, :replace)
      end

      cart
    end)
  end

  # MARK: sentences

  defp names_sentence(skipped, reason, one, many) do
    case for(%{reason: ^reason, name: name} <- skipped, do: name) do
      [] -> nil
      [name] -> "#{name} #{one}."
      names -> "#{length(names)} items #{many}: #{Enum.join(names, ", ")}."
    end
  end

  defp options_sentence(0), do: nil
  defp options_sentence(1), do: "1 item had customizations; add it again from the store."
  defp options_sentence(n), do: "#{n} items had customizations; add them again from the store."

  defp repriced_sentence(0), do: nil
  defp repriced_sentence(1), do: "The price changed for 1 item."
  defp repriced_sentence(n), do: "Prices changed for #{n} items."
end
