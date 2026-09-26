defmodule Udo.Admin.AdminUsers do
  @moduledoc """
  Back-office context for user management, identity verification,
  and deep profile inspection in the admin panel.
  """

  import Ecto.Query, warn: false
  alias Udo.Repo
  alias Udo.Admin.AdminProfile

  @doc """
  Returns a list of all profiles ordered by creation date.
  """
  def list_profiles do
    Repo.all(from p in AdminProfile, order_by: [desc: p.created_at])
  end

  @doc """
  Gets a single admin profile by ID with all 50+ fields.
  Raises Ecto.NoResultsError if not found.
  """
  def get_profile!(id), do: Repo.get!(AdminProfile, id)

  @doc """
  Searches profiles by name, email, or role.
  """
  def search_profiles(query_string) when is_binary(query_string) do
    search = "%#{query_string}%"

    from(p in AdminProfile,
      where:
        ilike(p.email, ^search) or
          ilike(p.name, ^search) or
          ilike(p.first_name, ^search) or
          ilike(p.last_name, ^search) or
          ilike(p.role, ^search),
      order_by: [desc: p.created_at]
    )
    |> Repo.all()
  end
end
