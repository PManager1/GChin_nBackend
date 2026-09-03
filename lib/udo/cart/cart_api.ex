defmodule Udo.CartAPI do
  @moduledoc """
  Database operations for shopping cart items.

  Uses Ecto with `Udo.Repo` to talk directly to PostgreSQL.
  Supports upserts via the unique index on (user_id, store_id, product_id).
  """

  import Ecto.Query
  alias Udo.CartItem
  alias Udo.Repo

  @doc """
  Saves cart items for a user and store, upserting on conflict.

  Deletes any existing cart items for this user+store first,
  then inserts the new items. This ensures re-saving replaces old data
  rather than accumulating duplicates.
  """

  @spec save_cart_items(binary(), binary(), [map()]) ::
          {:ok, integer()} | {:error, term()}
  # def save_cart_items(user_id, store_id, items)
  #     when is_binary(user_id) and is_binary(store_id) and is_list(items) do
  #   Repo.transaction(fn ->
  #     # Delete existing items for this user+store
  #     Repo.delete_all(
  #       from c in CartItem,
  #         where: c.user_id == ^user_id and c.store_id == ^store_id
  #     )

  #     now = DateTime.utc_now() |> DateTime.truncate(:second)

  #     # Map items into plain attribute maps for insert_all
  #     rows =
  #       Enum.map(items, fn item ->
  #         %{
  #           user_id: user_id,
  #           store_id: store_id,
  #           product_id: item["productId"] || item[:product_id],
  #           name: item["name"] || item[:name],
  #           price: item["price"] || item[:price] || 0.0,
  #           quantity: item["quantity"] || item[:quantity] || 1,
  #           image: item["image"] || item[:image] || "",
  #           note: item["note"] || item[:note] || "",
  #           replacements: item["replacements"] || item[:replacements] || [],
  #           inserted_at: now,
  #           updated_at: now
  #         }
  #       end)

  #     Repo.insert_all(CartItem, rows,
  #       on_conflict: :replace_all,
  #       conflict_target: [:user_id, :store_id, :product_id]
  #     )
  #   end)
  # end

  def save_cart_items(user_id, store_id, items)
      when is_binary(user_id) and is_binary(store_id) and is_list(items) do
    Repo.transaction(fn ->
      # Delete existing items for this user+store
      Repo.delete_all(
        from c in CartItem,
          where: c.user_id == ^user_id and c.store_id == ^store_id
      )

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # Map items into plain attribute maps for insert_all
      rows =
        Enum.map(items, fn item ->
          raw_name = item["name"] || item[:name] || "item"

          # Resolve product_id safely so it never hits the database as nil
          prod_id =
            item["productId"] || item[:productId] ||
              item["product_id"] || item[:product_id] ||
              item["id"] || item[:id] ||
              slugify(raw_name)

          # Ensure replacements is a map, not a list
          raw_replacements = item["replacements"] || item[:replacements]
          replacements_map = if is_map(raw_replacements), do: raw_replacements, else: %{}

          %{
            user_id: user_id,
            store_id: store_id,
            product_id: prod_id,
            name: raw_name,
            price: item["price"] || item[:price] || 0.0,
            quantity: item["quantity"] || item[:quantity] || 1,
            image: item["image"] || item[:image] || "",
            note: item["note"] || item[:note] || "",
            replacements: replacements_map,
            inserted_at: now,
            updated_at: now
          }
        end)

      Repo.insert_all(CartItem, rows,
        on_conflict: :replace_all,
        conflict_target: [:user_id, :store_id, :product_id]
      )
    end)
  end

  defp slugify(name) do
    String.downcase(name)
    |> String.replace(~r/[^\w\s-]/u, "")
    |> String.replace(~r/\s+/, "-")
  end

  @doc """
  Fetches all cart items for a specific user and store.
  """
  @spec fetch_cart_items(binary(), binary()) :: [CartItem.t()] | []
  def fetch_cart_items(user_id, store_id)
      when is_binary(user_id) and is_binary(store_id) do
    CartItem
    |> where([c], c.user_id == ^user_id and c.store_id == ^store_id)
    |> order_by([c], asc: c.inserted_at)
    |> Repo.all()
  end

  @doc """
  Returns the most recently updated active cart summary for a user
  (any store with cart items > 0).

  Groups by both `store_id` and `updated_at` to prevent PostgreSQL
  grouping errors. Returns `{:ok, %{store_id: ..., item_count: ...}}`
  or `:error` when the user has no active carts.
  """
  @spec get_active_cart_summary(binary()) :: {:ok, map()} | :error
  def get_active_cart_summary(user_id) when is_binary(user_id) do
    case from(
           c in "carts",
           where: c.user_id == ^user_id and c.quantity > 0,
           group_by: [c.store_id, c.updated_at],
           order_by: [desc: c.updated_at],
           limit: 1,
           select: %{store_id: c.store_id, item_count: sum(c.quantity)}
         )
         |> Udo.Repo.one() do
      nil -> :error
      row -> {:ok, row}
    end
  end
end
