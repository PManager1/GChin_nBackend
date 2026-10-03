defmodule Udo.Brands.BrandSearch do
  @moduledoc """
  Text search over brands (name, tags, search_aliases). Ported from the Go
  backend's SearchBrandsByTag and shared by every route that searches brands
  by text, so aliases, plurals and separators behave the same on every screen.

  Matching is separator-insensitive on both sides: the query and the stored
  values are lowercased and stripped of everything that isn't a letter or a
  digit, so "chick fil a" matches "Chick-fil-A" and "heb" matches "H.E.B".
  `normalize/1` and the SQL in `norm/1` must stay identical.
  """

  import Ecto.Query

  alias Udo.Brands.Brand
  alias Udo.Repo

  @min_length 2
  @default_limit 10

  # SQL twin of normalize/1.
  defmacrop norm(field) do
    quote do
      fragment("regexp_replace(lower(?), '[^[:alnum:]]+', '', 'g')", unquote(field))
    end
  end

  # True when any normalized element of the array column equals / is LIKE the value.
  defmacrop any_eq(field, value) do
    quote do
      fragment(
        "EXISTS (SELECT 1 FROM unnest(?) AS t(v) WHERE regexp_replace(lower(t.v), '[^[:alnum:]]+', '', 'g') = ?)",
        unquote(field),
        unquote(value)
      )
    end
  end

  defmacrop any_like(field, pattern) do
    quote do
      fragment(
        "EXISTS (SELECT 1 FROM unnest(?) AS t(v) WHERE regexp_replace(lower(t.v), '[^[:alnum:]]+', '', 'g') LIKE ?)",
        unquote(field),
        unquote(pattern)
      )
    end
  end

  @doc "Lowercases and strips every non-alphanumeric character (Unicode-aware)."
  def normalize(text) when is_binary(text) do
    text |> String.downcase() |> String.replace(~r/[^[:alnum:]]+/u, "")
  end

  def normalize(_text), do: ""

  @doc """
  The normalized terms to match for a query: the query itself, plus its
  singular when it ends in "s" ("pizzas" -> "pizza"). Empty when the
  normalized query is too short to search.
  """
  def terms(q) do
    nq = normalize(q)

    cond do
      String.length(nq) < @min_length -> []
      String.length(nq) > 3 and String.ends_with?(nq, "s") -> [nq, String.slice(nq, 0..-2//1)]
      true -> [nq]
    end
  end

  @doc "Active brands matching `q`, best matches first."
  def search(q, limit \\ @default_limit) do
    case terms(q) do
      [] ->
        []

      terms ->
        Brand
        |> where([b], b.is_active)
        |> filter(terms)
        |> rank(terms)
        |> limit(^limit)
        |> Repo.all()
    end
  end

  @doc "Keeps brands where any term is a substring of the name, a tag or an alias."
  def filter(query, terms) do
    condition =
      Enum.reduce(terms, dynamic(false), fn term, acc ->
        pattern = "%" <> term <> "%"

        dynamic(
          [b],
          ^acc or like(norm(b.name), ^pattern) or any_like(b.tags, ^pattern) or
            any_like(b.search_aliases, ^pattern)
        )
      end)

    where(query, ^condition)
  end

  @doc """
  Orders by the best tier any term reaches, then by name:
  0 exact name/alias, 1 name prefix, 2 exact tag or alias/tag prefix,
  3 name contains, 4 alias/tag contains.
  """
  def rank(query, terms) do
    best =
      terms
      |> Enum.map(&tier/1)
      |> Enum.reduce(fn tier, acc -> dynamic(fragment("LEAST(?, ?)", ^acc, ^tier)) end)

    order_by(query, [b], ^[asc: best, asc: dynamic([b], b.name), asc: dynamic([b], b.id)])
  end

  defp tier(term) do
    prefix = term <> "%"
    contains = "%" <> term <> "%"

    dynamic(
      [b],
      fragment(
        "CASE WHEN ? OR ? THEN 0 WHEN ? THEN 1 WHEN ? OR ? OR ? THEN 2 WHEN ? THEN 3 ELSE 4 END",
        norm(b.name) == ^term,
        any_eq(b.search_aliases, ^term),
        like(norm(b.name), ^prefix),
        any_eq(b.tags, ^term),
        any_like(b.search_aliases, ^prefix),
        any_like(b.tags, ^prefix),
        like(norm(b.name), ^contains)
      )
    )
  end
end
