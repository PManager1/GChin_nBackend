defmodule Udo.Search do
  @moduledoc """
  Search for the iOS search screen (SearchFood.swift): brand autocomplete plus
  each user's recent searches and recently visited stores.
  """

  import Ecto.Query

  alias Udo.Brands.{Brand, BrandSearch}
  alias Udo.Repo
  alias Udo.Search.{SearchBrandVisit, SearchQuery}

  @max_query_length 100
  @recent_searches_limit 10
  @matching_searches_limit 5
  @recent_brands_limit 20

  def max_query_length, do: @max_query_length

  @doc "Trims and collapses whitespace runs to one space. Non-strings become \"\"."
  def clean_query(q) when is_binary(q), do: q |> String.trim() |> String.replace(~r/\s+/u, " ")
  def clean_query(_q), do: ""

  def search_brands(q), do: BrandSearch.search(q)

  @doc """
  The user's recent searches, newest first. With a searchable `q`, only the
  ones containing it (separator-insensitive).
  """
  def list_recent_searches(user_id, q \\ "") do
    base =
      from s in SearchQuery,
        where: s.user_id == ^user_id,
        order_by: [desc: s.last_used_at, desc: s.id]

    case BrandSearch.terms(q) do
      [] ->
        base |> limit(@recent_searches_limit) |> Repo.all()

      [nq | _] ->
        base
        |> where([s], like(s.normalized_query, ^("%" <> nq <> "%")))
        |> limit(@matching_searches_limit)
        |> Repo.all()
    end
  end

  @doc "The user's recently visited active brands, newest first, as `%{brand: brand, visit: visit}`."
  def list_recent_brands(user_id) do
    Repo.all(
      from v in SearchBrandVisit,
        join: b in assoc(v, :brand),
        where: v.user_id == ^user_id and b.is_active,
        order_by: [desc: v.last_visited_at, desc: v.id],
        limit: @recent_brands_limit,
        select: %{brand: b, visit: v}
    )
  end

  @doc """
  Records a submitted search and/or a visited brand in one transaction, so a
  bad brand id doesn't leave a half-saved request.

  Errors: `:missing`, `:invalid_query`, `:unknown_brand`.
  """
  def record_history(_user_id, nil, nil), do: {:error, :missing}

  def record_history(user_id, query, brand_id) do
    now = DateTime.utc_now()

    Repo.transact(fn ->
      with :ok <- maybe_record_query(user_id, query, now),
           :ok <- maybe_record_brand(user_id, brand_id, now) do
        {:ok, :recorded}
      end
    end)
  end

  defp maybe_record_query(_user_id, nil, _now), do: :ok

  defp maybe_record_query(user_id, raw, now) do
    query = clean_query(raw)
    nq = BrandSearch.normalize(query)

    if String.length(nq) < 2 or String.length(query) > @max_query_length do
      {:error, :invalid_query}
    else
      Repo.insert!(
        %SearchQuery{user_id: user_id, normalized_query: nq, query: query, last_used_at: now},
        on_conflict:
          from(s in SearchQuery,
            update: [
              inc: [count: 1],
              set: [
                query: fragment("EXCLUDED.query"),
                last_used_at: fragment("EXCLUDED.last_used_at"),
                updated_at: fragment("EXCLUDED.updated_at")
              ]
            ]
          ),
        conflict_target: [:user_id, :normalized_query]
      )

      prune(SearchQuery, :last_used_at, user_id, @recent_searches_limit)
    end
  end

  defp maybe_record_brand(_user_id, nil, _now), do: :ok

  defp maybe_record_brand(user_id, brand_id, now) when is_binary(brand_id) do
    if Repo.exists?(from b in Brand, where: b.id == ^brand_id and b.is_active) do
      Repo.insert!(
        %SearchBrandVisit{user_id: user_id, brand_id: brand_id, last_visited_at: now},
        on_conflict:
          from(v in SearchBrandVisit,
            update: [
              inc: [count: 1],
              set: [
                last_visited_at: fragment("EXCLUDED.last_visited_at"),
                updated_at: fragment("EXCLUDED.updated_at")
              ]
            ]
          ),
        conflict_target: [:user_id, :brand_id]
      )

      prune(SearchBrandVisit, :last_visited_at, user_id, @recent_brands_limit)
    else
      {:error, :unknown_brand}
    end
  end

  defp maybe_record_brand(_user_id, _brand_id, _now), do: {:error, :unknown_brand}

  # Keeps only the user's newest `keep` rows (id breaks timestamp ties).
  defp prune(schema, timestamp, user_id, keep) do
    newest =
      from r in schema,
        where: r.user_id == ^user_id,
        order_by: [desc: field(r, ^timestamp), desc: r.id],
        limit: ^keep,
        select: r.id

    from(r in schema, where: r.user_id == ^user_id and r.id not in subquery(newest))
    |> Repo.delete_all()

    :ok
  end

  @doc "Clears the user's history. `type` is :searches, :brands or :all."
  def clear_history(user_id, :searches), do: delete_for(SearchQuery, user_id)
  def clear_history(user_id, :brands), do: delete_for(SearchBrandVisit, user_id)

  def clear_history(user_id, :all) do
    delete_for(SearchQuery, user_id)
    delete_for(SearchBrandVisit, user_id)
  end

  defp delete_for(schema, user_id) do
    from(r in schema, where: r.user_id == ^user_id) |> Repo.delete_all()
    :ok
  end
end
