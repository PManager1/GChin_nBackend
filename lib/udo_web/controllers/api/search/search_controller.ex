defmodule UdoWeb.Api.SearchController do
  use UdoWeb, :controller

  alias Udo.Search

  # Whitelists, so user input never becomes an atom.
  @includes %{"brands" => :brands, "history" => :history}
  @clear_types %{"searches" => :searches, "brands" => :brands, "all" => :all}

  # GET /api/v1/search?include=brands|history|brands,history&q=
  # iOS loads history once on appear (include=history) and only brands while typing.
  def index(conn, params) do
    query = Search.clean_query(params["q"])

    with :ok <- check_length(query),
         {:ok, include} <- parse_include(params["include"], query) do
      user_id = conn.assigns.current_user.id
      history? = :history in include

      render(conn, :index,
        query: query,
        brands: if(:brands in include, do: Search.search_brands(query)),
        recent_searches: if(history?, do: Search.list_recent_searches(user_id, query)),
        recent_brands: if(history?, do: Search.list_recent_brands(user_id))
      )
    else
      {:error, message} -> bad_request(conn, message)
    end
  end

  # GET /api/v1/brands/search-by-tag?q= (public; called by IC builds since June 2026)
  def search_by_tag(conn, params) do
    query = Search.clean_query(params["q"])

    case check_length(query) do
      :ok -> render(conn, :brands, brands: Search.search_brands(query))
      {:error, message} -> bad_request(conn, message)
    end
  end

  # POST /api/v1/search/history  {"query": "Pizza"} and/or {"brandId": "..."}
  def record(conn, params) do
    user_id = conn.assigns.current_user.id

    case Search.record_history(user_id, params["query"], params["brandId"]) do
      {:ok, _} ->
        json(conn, %{success: true})

      {:error, reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: record_error(reason)})
    end
  end

  # DELETE /api/v1/search/history?type=searches|brands|all  (type is required)
  def clear(conn, params) do
    case Map.fetch(@clear_types, params["type"]) do
      {:ok, type} ->
        :ok = Search.clear_history(conn.assigns.current_user.id, type)
        json(conn, %{success: true})

      :error ->
        bad_request(conn, "type must be one of searches, brands, all")
    end
  end

  defp check_length(query) do
    if String.length(query) > Search.max_query_length(),
      do: {:error, "q must be at most #{Search.max_query_length()} characters"},
      else: :ok
  end

  defp parse_include(nil, ""), do: {:ok, [:history]}
  defp parse_include(nil, _query), do: {:ok, [:brands]}

  defp parse_include(include, query) when is_binary(include) do
    parts = include |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    cond do
      parts == [] -> parse_include(nil, query)
      Enum.all?(parts, &Map.has_key?(@includes, &1)) -> {:ok, Enum.map(parts, &@includes[&1])}
      true -> {:error, "include must be brands, history, or brands,history"}
    end
  end

  defp parse_include(_include, _query),
    do: {:error, "include must be brands, history, or brands,history"}

  defp record_error(:missing), do: "query or brandId is required"

  defp record_error(:invalid_query),
    do: "query must have 2-#{Search.max_query_length()} characters"

  defp record_error(:unknown_brand), do: "unknown brand"

  defp bad_request(conn, message) do
    conn |> put_status(:bad_request) |> json(%{error: message})
  end
end
