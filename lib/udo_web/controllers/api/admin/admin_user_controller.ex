defmodule UdoWeb.Admin.AdminUserController do
  use UdoWeb, :controller

  alias Udo.Admin.AdminUsers

  @doc """
  GET /api/v1/admin/users
  Returns a JSON summary list of all user profiles. Optional query param ?search=
  """
  def index(conn, params) do
    profiles =
      case Map.get(params, "search") do
        query when is_binary(query) and query != "" ->
          AdminUsers.search_profiles(query)

        _ ->
          AdminUsers.list_profiles()
      end

    render(conn, :index, profiles: profiles)
  end

  @doc """
  GET /api/v1/admin/users/:id
  Returns full JSON details for a single profile.
  """
  def show(conn, %{"id" => id}) do
    case AdminUsers.get_profile(id) do
      {:ok, profile} -> render(conn, :show, profile: profile)
      {:error, reason} -> error(conn, reason)
    end
  end

  @doc """
  PATCH /api/v1/admin/users/:id/role  body: {"roles": ["user", "driver"]}
  """
  def update_roles(conn, %{"id" => id} = params) do
    case AdminUsers.update_roles(id, params["roles"]) do
      {:ok, profile} -> json(conn, %{data: %{id: profile.id, role: profile.role, roles: profile.roles}})
      {:error, reason} -> error(conn, reason)
    end
  end

  @doc """
  PATCH /api/v1/admin/users/:id/status  body: {"status": "active"}
  """
  def update_status(conn, %{"id" => id} = params) do
    case AdminUsers.update_status(id, params["status"]) do
      {:ok, profile} -> json(conn, %{data: %{id: profile.id, account_status: profile.account_status}})
      {:error, reason} -> error(conn, reason)
    end
  end

  @doc """
  GET /api/v1/admin/users/:id/addresses
  """
  def addresses(conn, %{"id" => id}) do
    case AdminUsers.list_addresses(id) do
      {:ok, addresses} -> render(conn, :addresses, addresses: addresses)
      {:error, reason} -> error(conn, reason)
    end
  end

  @doc """
  DELETE /api/v1/admin/users/:id
  Permanently removes the user's addresses, profile and user record.
  """
  def delete(conn, %{"id" => id}) do
    case AdminUsers.delete_user(id) do
      :ok -> json(conn, %{ok: true})
      {:error, reason} -> error(conn, reason)
    end
  end

  defp error(conn, :not_found), do: send_error(conn, :not_found, "User not found")
  defp error(conn, :invalid_roles), do: send_error(conn, :unprocessable_entity, "roles must be a non-empty list of strings")
  defp error(conn, :invalid_status), do: send_error(conn, :unprocessable_entity, "status must be one of: active, account_under_review, deactivated")
  defp error(conn, :has_linked_data), do: send_error(conn, :conflict, "User has orders or messages and can't be deleted. Deactivate them instead.")
  defp error(conn, %Ecto.Changeset{} = cs), do: send_error(conn, :unprocessable_entity, inspect(cs.errors))
  defp error(conn, reason) when is_binary(reason), do: send_error(conn, :unprocessable_entity, reason)
  defp error(conn, reason), do: send_error(conn, :unprocessable_entity, inspect(reason))

  defp send_error(conn, status, msg) do
    conn
    |> put_status(status)
    |> json(%{error: msg})
  end
end
