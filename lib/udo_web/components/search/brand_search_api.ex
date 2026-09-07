defmodule Udo.BrandSearchAPI do
  @moduledoc """
  HTTP client for the AWS/Mongo brand-search backend (existing Go API,
  not Supabase). Read-only for now: search-by-tag and single-brand fetch.
  """

  @doc """
  Searches brands by tag/name. Returns {:ok, [%{id:, name:, logo_url:}]}.
  Mirrors the old Svelte app's 2-character minimum and result cap.
  """
  def search(query) when is_binary(query) do
    trimmed = String.trim(query)

    if String.length(trimmed) < 2 do
      {:ok, []}
    else
      url = api_base() <> "brands/search-by-tag"

      case Req.get(url, params: [q: trimmed], receive_timeout: 8_000) do
        {:ok, %{status: 200, body: %{"brands" => brands}}} when is_list(brands) ->
          {:ok, brands |> Enum.take(6) |> Enum.map(&normalize/1)}

        {:ok, %{status: 200}} ->
          {:ok, []}

        {:ok, %{status: status}} ->
          {:error, {:unexpected_status, status}}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @doc "Fetches full brand detail — used by the store page later, not by search itself."
  def get_brand(id) when is_binary(id) do
    case Req.get(api_base() <> "brands/#{id}", receive_timeout: 8_000) do
      {:ok, %{status: 200, body: body}} when is_map(body) -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:unexpected_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize(brand) do
    %{
      id: brand["id"],
      name: brand["name"],
      logo_url: brand["logoUrl"] || ""
    }
  end

  defp api_base do
    Application.get_env(:udo, :brand_api_base) ||
      "https://tcdlm857gf.execute-api.us-east-1.amazonaws.com/dev/api/v1/"
  end
end
