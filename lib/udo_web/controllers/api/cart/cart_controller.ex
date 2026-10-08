defmodule UdoWeb.Api.CartController do
  @moduledoc """
  The apps' saved cart per store, the same one the web uses (`Udo.Carts`).
  Every action touches only the signed-in user's cart, and every write answers
  with the whole cart, so the app just replaces what it shows.

  Prices come from the store's catalog by `product_id`; a price, name or image in
  the request is ignored. Quantities are absolute (0 removes a line), 0–99 per line.
  Food stores keep their cart on the phone (`server_cart: false`): reads return an
  empty cart, writes are refused with `local_cart_store`.
  """
  use UdoWeb, :controller

  alias Udo.{Brands, Carts, Products, Repo}
  alias Udo.Brands.Brand

  @max_merge_lines 100

  def active(conn, _params) do
    json(conn, %{success: true, carts: Carts.list_active_carts(current_user_id(conn))})
  end

  def show(conn, %{"brand_id" => brand_id}) do
    case Repo.get(Brand, brand_id) do
      %Brand{brand_type: type} = brand ->
        if Brands.server_cart?(type),
          do: render_cart(conn, brand_id),
          else: render(conn, :show, cart: nil, brand_id: brand.id, server_cart: false)

      # Unknown store: nothing saved for it.
      nil ->
        render_cart(conn, brand_id)
    end
  end

  @doc "PUT /carts/:brand_id/items {product_id, quantity}: sets that product's line to exactly `quantity`."
  def put_item(conn, %{"brand_id" => brand_id} = params) do
    with {:ok, brand} <- writable_brand(brand_id),
         {:ok, qty} <- quantity(params["quantity"]),
         {:ok, row} <- product(brand, params["product_id"], qty),
         {:ok, _} <- Carts.set_line(current_user_id(conn), brand, row, qty) do
      render_cart(conn, brand.id)
    else
      error -> refuse(conn, error)
    end
  end

  @doc "POST /carts/:brand_id/items {product_id} (older clients): one more of that product."
  def add_item(conn, %{"brand_id" => brand_id} = params) do
    with {:ok, brand} <- writable_brand(brand_id),
         {:ok, row} <- product(brand, params["product_id"], 1),
         qty = current_quantity(current_user_id(conn), brand.id, row.product_id) + 1,
         {:ok, qty} <- quantity(qty),
         {:ok, _} <- Carts.set_line(current_user_id(conn), brand, row, qty) do
      render_cart(conn, brand.id)
    else
      error -> refuse(conn, error)
    end
  end

  @doc "PUT /carts/:brand_id/items/:product_key {quantity} (older clients): only the quantity changes."
  def update_quantity(conn, %{"brand_id" => brand_id, "product_key" => key} = params) do
    with {:ok, brand} <- writable_brand(brand_id),
         {:ok, qty} <- quantity(params["quantity"]),
         {:ok, _} <- Carts.set_quantity(current_user_id(conn), brand.id, key, qty) do
      render_cart(conn, brand.id)
    else
      error -> refuse(conn, error)
    end
  end

  @doc "DELETE /carts/:brand_id: empties that store's cart."
  def clear(conn, %{"brand_id" => brand_id}) do
    with {:ok, brand} <- writable_brand(brand_id) do
      Carts.clear_cart(current_user_id(conn), brand.id)
      render_cart(conn, brand.id)
    else
      error -> refuse(conn, error)
    end
  end

  @doc """
  POST /carts/:brand_id/merge {lines: [{product_id, quantity}]}: the phone's local
  cart joins the saved one at sign-in. The server's quantity wins for a product
  already there. Lines at 0 or below are ignored; the same product twice counts
  once with the quantities added. Products the store no longer sells are left out
  and listed in `skipped`.
  """
  def merge(conn, %{"brand_id" => brand_id} = params) do
    lines = if is_list(params["lines"]), do: params["lines"], else: []

    with {:ok, brand} <- writable_brand(brand_id),
         :ok <- if(length(lines) <= @max_merge_lines, do: :ok, else: {:error, :too_many_lines}),
         {:ok, wanted} <- merge_quantities(lines) do
      rows = Products.cart_rows(brand.id, Map.keys(wanted))
      {found, missing} = Enum.split_with(wanted, fn {id, _qty} -> Map.has_key?(rows, id) end)

      with {:ok, _} <- Carts.merge_lines(current_user_id(conn), brand, Enum.map(found, fn {id, qty} -> {rows[id], qty} end)) do
        skipped = for {id, _qty} <- missing, do: %{product_id: id, reason: "unavailable"}
        render(conn, :show, cart: cart(conn, brand.id), brand_id: brand.id, server_cart: true, skipped: skipped)
      end
    end
    |> case do
      %Plug.Conn{} = conn -> conn
      error -> refuse(conn, error)
    end
  end

  # MARK: helpers

  # The API's signed-in user (UdoWeb.Plugs.ApiAuth); never an id from the request.
  defp current_user_id(conn), do: conn.assigns.current_user.id

  defp render_cart(conn, brand_id) do
    render(conn, :show, cart: cart(conn, brand_id), brand_id: brand_id, server_cart: true)
  end

  defp cart(conn, brand_id), do: Carts.get_cart(current_user_id(conn), brand_id)

  defp writable_brand(brand_id) do
    case Repo.get(Brand, brand_id) do
      nil -> {:error, :brand_not_found}
      %Brand{brand_type: type} = brand -> if Brands.server_cart?(type), do: {:ok, brand}, else: {:error, :local_cart_store}
    end
  end

  # Whole numbers 0–99. JSON may carry "3" or 3.0 from some clients.
  defp quantity(q) when is_integer(q) and q < 0, do: {:ok, 0}
  defp quantity(q) when is_integer(q) and q <= 99, do: {:ok, q}
  defp quantity(q) when is_integer(q), do: {:error, :quantity_too_large}
  defp quantity(q) when is_float(q) and q == trunc(q), do: quantity(trunc(q))

  defp quantity(q) when is_binary(q) do
    case Integer.parse(q) do
      {n, ""} -> quantity(n)
      _ -> {:error, :invalid_quantity}
    end
  end

  defp quantity(_q), do: {:error, :invalid_quantity}

  # Removing a line needs no catalog row: a product the store stopped selling can
  # always be taken out of the cart.
  defp product(_brand, id, _qty) when id in [nil, ""], do: {:error, :product_required}

  defp product(brand, id, qty) do
    id = to_string(id)

    case Products.cart_rows(brand.id, [id]) do
      %{^id => row} -> {:ok, row}
      _ when qty == 0 -> {:ok, %{product_id: id}}
      _ -> {:error, :unavailable}
    end
  end

  defp current_quantity(user_id, brand_id, product_id) do
    case Carts.get_cart(user_id, brand_id) do
      nil -> 0
      cart -> Enum.find_value(cart.items, 0, &(&1.product_key == product_id && &1.quantity))
    end
  end

  defp merge_quantities(lines) do
    Enum.reduce_while(lines, {:ok, %{}}, fn line, {:ok, acc} ->
      with id when is_binary(id) and id != "" <- line["product_id"] || {:error, :product_required},
           {:ok, qty} <- quantity(line["quantity"]) do
        {:cont, {:ok, if(qty > 0, do: Map.update(acc, id, qty, &min(&1 + qty, Carts.max_quantity())), else: acc)}}
      else
        {:error, _} = error -> {:halt, error}
        _ -> {:halt, {:error, :product_required}}
      end
    end)
  end

  defp refuse(conn, {:error, reason}) do
    {status, message} =
      case reason do
        :brand_not_found -> {:not_found, "We couldn't find this store."}
        :local_cart_store -> {:unprocessable_entity, "This store's cart stays on your phone."}
        :unavailable -> {:unprocessable_entity, "This item is no longer available."}
        :product_required -> {:unprocessable_entity, "Choose an item from the store."}
        :invalid_quantity -> {:unprocessable_entity, "Quantities are whole numbers."}
        :quantity_too_large -> {:unprocessable_entity, "You can add up to #{Carts.max_quantity()} of one item."}
        :too_many_lines -> {:unprocessable_entity, "Your cart is full."}
        :not_found -> {:not_found, "That item isn't in your cart."}
        _ -> {:unprocessable_entity, "We couldn't update your cart. Please try again."}
      end

    conn |> put_status(status) |> json(%{success: false, error: to_string(reason), message: message})
  end
end
