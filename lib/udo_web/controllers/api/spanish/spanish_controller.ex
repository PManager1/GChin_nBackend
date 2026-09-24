defmodule UdoWeb.Api.SpanishController do
  use UdoWeb, :controller

  alias Udo.Spanish

  def index(conn, _params) do
    user = conn.assigns[:current_user]
    render(conn, :index, words: Spanish.list_words(user.id))
  end

  def show(conn, %{"id" => id}) do
    user = conn.assigns[:current_user]

    case Spanish.get_word(user.id, id) do
      {:ok, word} -> render(conn, :show, word: word)
      {:error, :not_found} -> not_found(conn)
    end
  end

  def create(conn, params) do
    user = conn.assigns[:current_user]

    case Spanish.create_word(user.id, params) do
      {:ok, word} ->
        conn |> put_status(:created) |> render(:show, word: word)

      {:error, %Ecto.Changeset{} = changeset} ->
        validation_error(conn, changeset)
    end
  end

  # Handles both PUT (edit english/spanish/sentence) and PATCH (mastery only).
  def update(conn, %{"id" => id} = params) do
    user = conn.assigns[:current_user]

    case Spanish.update_word(user.id, id, params) do
      {:ok, word} -> render(conn, :show, word: word)
      {:error, :not_found} -> not_found(conn)
      {:error, %Ecto.Changeset{} = changeset} -> validation_error(conn, changeset)
    end
  end

  def delete(conn, %{"id" => id}) do
    user = conn.assigns[:current_user]

    case Spanish.delete_word(user.id, id) do
      {:ok, _word} -> json(conn, %{message: "Word deleted successfully"})
      {:error, :not_found} -> not_found(conn)
    end
  end

  defp not_found(conn) do
    conn |> put_status(:not_found) |> json(%{error: "Word not found"})
  end

  defp validation_error(conn, changeset) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Validation failed", details: translate_errors(changeset)})
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        to_string(Map.get(opts, String.to_existing_atom(key), key))
      end)
    end)
  end
end
