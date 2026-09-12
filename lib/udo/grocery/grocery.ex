defmodule Udo.Grocery do
  alias Udo.Repo
  alias Udo.Grocery.BrandAisle

  def get_store_aisles(brand_id) do
    case Repo.get_by(BrandAisle, brand_id: brand_id) do
      nil -> {:ok, %{store: nil, aisles: []}}
      record -> {:ok, record}
    end
  end

  def save_store_aisles(brand_id, attrs) do
    attrs = Map.put(attrs, "brand_id", brand_id)

    case Repo.get_by(BrandAisle, brand_id: brand_id) do
      nil -> %BrandAisle{}
      record -> record
    end
    |> BrandAisle.changeset(attrs)
    |> Repo.insert_or_update()
  end

  def patch_item(brand_id, aisle_idx, item_idx, updated_item) do
    with {:ok, record} <- get_store_aisles(brand_id),
         aisles when is_list(aisles) <- record.aisles,
         {:ok, updated_aisles} <- update_nested_item(aisles, aisle_idx, item_idx, updated_item) do
      save_store_aisles(brand_id, %{"store" => record.store, "aisles" => updated_aisles})
    end
  end

  defp update_nested_item(aisles, aisle_idx, item_idx, updated_item) do
    case Enum.at(aisles, aisle_idx) do
      nil ->
        {:error, :aisle_not_found}

      aisle ->
        items = Map.get(aisle, "items", [])

        updated_items =
          List.update_at(items, item_idx, fn current ->
            Map.merge(current, updated_item)
          end)

        updated_aisle = Map.put(aisle, "items", updated_items)
        {:ok, List.replace_at(aisles, aisle_idx, updated_aisle)}
    end
  end
end
