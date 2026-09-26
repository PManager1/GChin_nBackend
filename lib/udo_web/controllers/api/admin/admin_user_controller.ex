defmodule UdoWeb.Admin.AdminUserController do
  use UdoWeb, :controller

  alias Udo.Admin.AdminUsers

  @doc """
  GET /api/admin/users
  Returns a JSON list of all admin user profiles. Optional query param ?search=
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
  GET /api/admin/users/:id
  Returns full JSON details for a single profile.
  """
  def show(conn, %{"id" => id}) do
    profile = AdminUsers.get_profile!(id)
    render(conn, :show, profile: profile)
  end
end
