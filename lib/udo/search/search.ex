defmodule Udo.Search do
  @moduledoc """
  Queries the BK backend for matching brands/stores via the search-by-tag endpoint.
  """

  alias Udo.Api

  @min_query_length 2
  @max_results 6

  @spec search(String.t()) :: [map()]
  def search(query) do
    q = String.trim(query)
    IO.inspect(q, label: "SEARCH QUERY TRIGGERED")

    if String.length(q) < @min_query_length do
      []
    else
      url = Api.base_url() <> "brands/search-by-tag"
      IO.inspect(url, label: "REQ URL")

      case Req.get(url, params: [q: q], receive_timeout: 5000) do
        {:ok, %Req.Response{status: 200, body: body}} ->
          IO.inspect(body, label: "REQ BODY SUCCESS")

          # Fallback check for different key structures in the response body
          brands =
            cond do
              is_map(body) and Map.has_key?(body, "brands") -> body["brands"]
              is_map(body) and Map.has_key?(body, "data") -> body["data"]
              is_list(body) -> body
              true -> []
            end

          brands
          |> List.wrap()
          |> Enum.take(@max_results)
          |> Enum.map(&normalize_brand/1)

        other ->
          IO.inspect(other, label: "REQ FAILED OR UNEXPECTED")
          []
      end
    end
  end

  defp normalize_brand(%{"id" => id, "name" => name} = brand) do
    %{
      id: to_string(id),
      name: name,
      logo_url: brand["logoUrl"] || brand["logo"] || "",
      banner_url: brand["bannerUrl"] || "",
      brand_type: brand["brandType"] || brand["type"] || "",
      tags: brand["tags"] || []
    }
  end

  defp normalize_brand(%{id: id, name: name} = brand) do
    %{
      id: to_string(id),
      name: name,
      logo_url: brand[:logoUrl] || brand[:logo] || "",
      banner_url: brand[:bannerUrl] || "",
      brand_type: brand[:brandType] || brand[:type] || "",
      tags: brand[:tags] || []
    }
  end

  defp normalize_brand(_), do: %{}
end
