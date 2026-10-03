defmodule Udo.TagParents do
  @moduledoc """
  Parent → child tag mappings (e.g. "dessert" → ["dessert", "donuts", "cake"]).
  The child order is its priority (1 = shown first).

  Stored in the `metadata` table as rows with type = "tag_parent". The mapping
  lives in the `data` jsonb column:

      %{"parent" => "dessert",
        "child_tags" => [%{"tag" => "dessert", "priority" => 1}, ...]}

  Used by the admin Tagging tab (SUS-this /admin/activate-brands).
  Port of TagParentController from the Go backend.
  """
  import Ecto.Query, warn: false

  alias Udo.{Metadata, Repo}

  @type_name "tag_parent"

  @doc "All mappings, oldest first, in API shape."
  def list_tag_parents do
    tag_parent_query()
    |> order_by([m], asc: m.inserted_at)
    |> Repo.all()
    |> Enum.map(&to_api/1)
  end

  @doc """
  Creates a mapping. Requires a parent. A child without a priority (or 0)
  gets its position (1, 2, ...), like Go.
  """
  def create_tag_parent(params) do
    case trim(params["parent"]) do
      parent when parent in [nil, ""] ->
        {:error, "parent is required"}

      parent ->
        children =
          params["child_tags"]
          |> clean_children()
          |> Enum.with_index(1)
          |> Enum.map(fn {child, i} ->
            if child["priority"] in [nil, 0], do: Map.put(child, "priority", i), else: child
          end)

        %Metadata{}
        |> Metadata.changeset(%{
          id: Metadata.new_id(),
          type: @type_name,
          data: %{"parent" => parent, "child_tags" => children}
        })
        |> Repo.insert()
        |> to_result()
    end
  end

  @doc "Replaces the child tags. Priorities follow the list order (1..n), like Go."
  def update_tag_parent(id, params) do
    case Repo.get_by(tag_parent_query(), id: id) do
      nil ->
        {:error, :not_found}

      row ->
        children =
          params["child_tags"]
          |> clean_children()
          |> Enum.with_index(1)
          |> Enum.map(fn {child, i} -> Map.put(child, "priority", i) end)

        row
        |> Metadata.changeset(%{data: Map.put(row.data || %{}, "child_tags", children)})
        |> Repo.update()
        |> to_result()
    end
  end

  def delete_tag_parent(id) do
    case Repo.get_by(tag_parent_query(), id: id) do
      nil -> {:error, :not_found}
      row -> row |> Repo.delete() |> to_result()
    end
  end

  # ── Private ──

  defp tag_parent_query, do: from(m in Metadata, where: m.type == @type_name)

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(_), do: nil

  # Keeps only %{"tag" => non-empty string}; priority is kept if it's an integer.
  defp clean_children(children) when is_list(children) do
    for %{"tag" => tag} = child <- children, is_binary(tag), String.trim(tag) != "" do
      priority = if is_integer(child["priority"]), do: child["priority"], else: nil
      %{"tag" => String.trim(tag), "priority" => priority}
    end
  end

  defp clean_children(_), do: []

  defp to_result({:ok, row}), do: {:ok, to_api(row)}
  defp to_result({:error, changeset}), do: {:error, changeset}

  # Same JSON shape the Go API returned (note: child_tags stays snake_case).
  defp to_api(%Metadata{} = row) do
    data = row.data || %{}

    %{
      id: row.id,
      parent: data["parent"],
      child_tags: data["child_tags"] || [],
      createdAt: row.inserted_at,
      updatedAt: row.updated_at
    }
  end
end
