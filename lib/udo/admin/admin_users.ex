defmodule Udo.Admin.AdminUsers do
  @moduledoc """
  Back-office context for user management, identity verification,
  and deep profile inspection in the admin panel.

  Note: `profiles.id` is the same as `users.id`, so phone numbers come from
  the `users` table and addresses are keyed by `addresses.user_id = profile.id`.
  Profile-returning functions yield `{%AdminProfile{}, phone}` tuples.
  """

  import Ecto.Query, warn: false
  alias Ecto.Multi
  alias Udo.Repo
  alias Udo.Accounts.User
  alias Udo.Address
  alias Udo.Admin.AdminProfile

  @valid_statuses ~w(active account_under_review deactivated)

  @doc """
  Admins: the profile has an "admin" role, or the user's email/phone is listed
  in the ADMIN_USERS env var (comma-separated).
  """
  def admin?(nil), do: false

  def admin?(%User{} = user) do
    allowlist =
      System.get_env("ADMIN_USERS", "")
      |> String.split(",", trim: true)
      |> Enum.map(&(&1 |> String.trim() |> String.downcase()))

    profile = Repo.get(AdminProfile, user.id)
    roles = (profile && profile.roles) || []

    Enum.any?(roles, &(String.downcase(&1) == "admin")) or
      Enum.any?([user.email, user.phone], &(&1 && String.downcase(&1) in allowlist))
  end

  defp base_query do
    from p in AdminProfile,
      left_join: u in User,
      on: u.id == p.id,
      select: {p, u.phone}
  end

  @doc """
  Returns a list of all profiles (with phone) ordered by creation date.
  """
  def list_profiles do
    base_query()
    |> order_by([p], desc: p.created_at)
    |> Repo.all()
  end

  @doc """
  Gets a single admin profile by ID with all 50+ fields, plus phone.
  Returns `{:ok, {profile, phone}}` or `{:error, :not_found}`.
  """
  def get_profile(id) do
    with {:ok, uuid} <- cast_id(id),
         {_profile, _phone} = result <- Repo.one(where(base_query(), [p], p.id == ^uuid)) do
      {:ok, result}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Searches profiles by name, email, or role.
  """
  def search_profiles(query_string) when is_binary(query_string) do
    search = "%#{query_string}%"

    base_query()
    |> where(
      [p, u],
      ilike(p.email, ^search) or
        ilike(p.name, ^search) or
        ilike(p.first_name, ^search) or
        ilike(p.last_name, ^search) or
        ilike(p.role, ^search) or
        ilike(u.phone, ^search)
    )
    |> order_by([p], desc: p.created_at)
    |> Repo.all()
  end

  @doc """
  Replaces a profile's roles. The first role becomes the primary `role`.
  """
  def update_roles(id, [_ | _] = roles) do
    if Enum.all?(roles, &(is_binary(&1) and &1 != "")) do
      update_profile_fields(id, roles: roles, role: hd(roles))
    else
      {:error, :invalid_roles}
    end
  end

  def update_roles(_id, _roles), do: {:error, :invalid_roles}

  @doc """
  Sets a profile's account status (#{Enum.join(@valid_statuses, ", ")}).
  """
  def update_status(id, status) when status in @valid_statuses do
    update_profile_fields(id, account_status: status)
  end

  def update_status(_id, _status), do: {:error, :invalid_status}

  @doc """
  Lists the saved delivery addresses for a profile.
  """
  def list_addresses(id) do
    case cast_id(id) do
      {:ok, uuid} -> {:ok, Udo.Addresses.list_user_addresses(uuid)}
      :error -> {:error, :not_found}
    end
  end

  @doc """
  Permanently deletes a user's addresses, profile and user row in one transaction.
  """
  def delete_user(id) do
    with {:ok, uuid} <- cast_id(id),
         %AdminProfile{} <- Repo.get(AdminProfile, uuid) do
      Multi.new()
      |> Multi.delete_all(:addresses, from(a in Address, where: a.user_id == ^uuid))
      |> Multi.delete_all(:profile, from(p in AdminProfile, where: p.id == ^uuid))
      |> Multi.delete_all(:user, from(u in User, where: u.id == ^uuid))
      |> Repo.transaction()
      |> case do
        {:ok, _} -> :ok
        {:error, _step, reason, _} -> {:error, reason}
      end
    else
      _ -> {:error, :not_found}
    end
  rescue
    e in Postgrex.Error -> {:error, Exception.message(e)}
  end

  defp update_profile_fields(id, fields) do
    with {:ok, uuid} <- cast_id(id),
         %AdminProfile{} = profile <- Repo.get(AdminProfile, uuid) do
      profile
      |> Ecto.Changeset.change(fields)
      |> Repo.update()
    else
      _ -> {:error, :not_found}
    end
  end

  defp cast_id(id), do: Ecto.UUID.cast(id)
end
