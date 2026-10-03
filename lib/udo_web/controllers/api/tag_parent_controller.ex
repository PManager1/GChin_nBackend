defmodule UdoWeb.Admin.TagParentController do
  @moduledoc """
  Admin API for the Tagging tab (parent → child tag mappings).
  Paths and JSON match what the Svelte admin calls (same as the Go API).
  """
  use UdoWeb, :controller

  alias Udo.TagParents

  # GET /api/v1/admin/tag-parents
  def index(conn, _params) do
    json(conn, TagParents.list_tag_parents())
  end

  # POST /api/v1/admin/tag-parents  body: {"parent": "dessert", "child_tags": [{"tag": "donuts"}, ...]}
  def create(conn, params) do
    case TagParents.create_tag_parent(params) do
      {:ok, tag_parent} -> conn |> put_status(:created) |> json(tag_parent)
      {:error, error} -> send_error(conn, error)
    end
  end

  # PUT /api/v1/admin/tag-parents/:id  body: {"child_tags": [...]}
  def update(conn, %{"id" => id} = params) do
    case TagParents.update_tag_parent(id, params) do
      {:ok, tag_parent} -> json(conn, tag_parent)
      {:error, error} -> send_error(conn, error)
    end
  end

  # DELETE /api/v1/admin/tag-parents/:id
  def delete(conn, %{"id" => id}) do
    case TagParents.delete_tag_parent(id) do
      {:ok, _tag_parent} -> json(conn, %{status: "deleted"})
      {:error, error} -> send_error(conn, error)
    end
  end

  # `message` is what the Svelte toast shows.
  defp send_error(conn, :not_found) do
    conn
    |> put_status(:not_found)
    |> json(%{error: "Tag parent not found", message: "Tag parent not found"})
  end

  defp send_error(conn, message) when is_binary(message) do
    conn |> put_status(:unprocessable_entity) |> json(%{error: message, message: message})
  end

  defp send_error(conn, %Ecto.Changeset{} = changeset) do
    errors =
      Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
        Enum.reduce(opts, msg, fn {key, value}, acc ->
          String.replace(acc, "%{#{key}}", to_string(value))
        end)
      end)

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Invalid tag parent", message: "Invalid tag parent", details: errors})
  end
end
