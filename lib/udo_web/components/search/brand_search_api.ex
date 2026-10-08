defmodule Udo.BrandSearchAPI do
  @moduledoc """
  HTTP client for the AWS/Mongo brand-search backend (existing Go API,
  not Supabase). Read-only: single-brand fetch and aisles. Brand search now
  runs in-app through Udo.Search.
  """

  @doc "Fetches full brand detail for the store page. Tests stub it with `Req.Test` via `config :udo, :brand_api_req_options`."
  def get_brand(id) when is_binary(id) do
    opts = Keyword.merge([receive_timeout: 8_000], Application.get_env(:udo, :brand_api_req_options, []))

    case Req.get(api_base() <> "brands/#{id}", opts) do
      {:ok, %{status: 200, body: body}} when is_map(body) -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:unexpected_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp api_base do
    Application.get_env(:udo, :brand_api_base) ||
      "https://tcdlm857gf.execute-api.us-east-1.amazonaws.com/dev/api/v1/"
  end


  @doc """
Fetches a brand's aisles (categories + items) for the store page.
Returns {:ok, [%{category:, items: [%{name:, price:, description:, image_url:, available:}]}]}
"""
def get_aisles(brand_id) when is_binary(brand_id) do
  case Req.get(api_base() <> "brands/#{brand_id}/aisles", receive_timeout: 10_000) do
    {:ok, %{status: 200, body: %{"aisles" => aisles}}} when is_list(aisles) ->
      {:ok, Enum.map(aisles, &normalize_aisle/1)}

    {:ok, %{status: 200}} ->
      {:ok, []}

    {:ok, %{status: status}} ->
      {:error, {:unexpected_status, status}}

    {:error, reason} ->
      {:error, reason}
  end
end

defp normalize_aisle(aisle) do
  %{
    category: aisle["category"] || "",
    items: aisle["items"] |> List.wrap() |> Enum.map(&normalize_item/1)
  }
end

defp normalize_item(item) do
  %{
    name: item["name"] || "",
    price: item["price"],
    description: item["description"] || "",
    available: Map.get(item, "available", true),
    image_url: best_image(item)
  }
end

# Prefer a real store-uploaded photo over the generic Instacart stock image, when present.
defp best_image(%{"storeImages" => images}) when is_list(images) and images != [] do
  primary = Enum.find(images, & &1["isPrimary"]) || hd(images)
  primary["url"]
end

defp best_image(item), do: item["raw_image_url"] || ""

end
