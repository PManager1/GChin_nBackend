defmodule Udo.Grocery.Ingest do
  alias Udo.Repo
  alias Udo.Grocery.BrandAisle

  def process_file_upload(temp_path, brand_id) do
    with {:ok, binary} <- File.read(temp_path),
         {:ok, decoded} <- Jason.decode(binary) do
      aisles = Map.get(decoded, "aisles", decoded)
      upsert_aisles(brand_id, aisles)
    end
  end

  defp upsert_aisles(brand_id, aisles) when is_list(aisles) do
    %BrandAisle{}
    |> BrandAisle.changeset(%{brand_id: brand_id, aisles: aisles})
    |> Repo.insert(
      on_conflict: {:replace, [:aisles, :updated_at]},
      conflict_target: :brand_id
    )
  end
  defp upsert_aisles(_brand_id, _invalid_format), do: {:error, :invalid_json_format}
end
