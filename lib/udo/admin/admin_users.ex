defmodule Udo.Admin.AdminUsers do
  @moduledoc """
  Back-office context for user management, identity verification,
  and deep profile inspection in the admin panel.

  Note: `profiles.id` is the same as `users.id`, so phone numbers come from
  the `users` table and addresses are keyed by `addresses.user_id = profile.id`.
  Profile-returning functions yield `{%AdminProfile{}, phone}` tuples.
  """

  import Ecto.Query, warn: false
  require Logger
  alias Ecto.Multi
  alias Udo.Repo
  alias Udo.Accounts.User
  alias Udo.Address
  alias Udo.Admin.AdminProfile

  @valid_statuses ~w(active account_under_review deactivated)
  @allowed_roles ~w(user customer driver provider restaurant-owner admin tester)
  @driver_roles ~w(driver provider)

  @doc "Roles an admin can give a user (lowercase)."
  def allowed_roles, do: @allowed_roles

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

  @doc """
  Testers: the profile has a "tester" role (any case). Testers get the test tools in the
  worker apps (mock orders, the "where to go" options after Accept). Admins are not
  testers unless they have the role too. The one rule for this: change it only here.
  """
  def tester?(nil), do: false
  def tester?(%{id: user_id}), do: Repo.exists?(where(testers_query(), [p], p.id == ^user_id))

  @doc "Profiles with the admin role, as a query (ids are user ids). Used for admin alerts."
  def admins_query do
    from p in AdminProfile,
      where: fragment("EXISTS (SELECT 1 FROM unnest(?) AS r WHERE lower(r) = 'admin')", p.roles),
      select: p.id
  end

  @doc "Profiles with the tester role, as a query (ids are user ids)."
  def testers_query do
    from p in AdminProfile,
      where: fragment("EXISTS (SELECT 1 FROM unnest(?) AS r WHERE lower(r) = 'tester')", p.roles),
      select: p.id
  end

  # `verification_photos` isn't loaded by default (it also holds the selfie list, Udo.Orders.Selfie):
  # these admin views ask for it, without the selfie keys, for the ID photos.
  defp base_query do
    from p in AdminProfile,
      left_join: u in User,
      on: u.id == p.id,
      select:
        {merge(p, %{
           verification_photos:
             fragment("? - 'selfies' - 'selfie_requested_at' - 'selfie_requested_by'", p.verification_photos)
         }), u.phone}
  end

  @doc """
  Returns profiles (with phone), newest first.
  Options: `:limit` and `:offset` for paging. No limit returns everyone.
  """
  def list_profiles(opts \\ []) do
    base_query()
    |> order_by([p], desc: p.created_at)
    |> paginate(opts)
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
  def search_profiles(query_string, opts \\ []) when is_binary(query_string) do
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
    |> paginate(opts)
    |> Repo.all()
  end

  defp paginate(query, opts) do
    query =
      case opts[:limit] do
        nil -> query
        n -> limit(query, ^n)
      end

    case opts[:offset] do
      nil -> query
      n -> offset(query, ^n)
    end
  end

  @doc """
  Replaces a profile's roles. The first role becomes the primary `role`.
  Roles are saved lowercase and must all be in `allowed_roles/0`; an empty list is refused.
  When this makes the user a driver, they're linked to the restaurant whose card they
  scanned (Udo.Referrals.attach_driver_ref/1).
  """
  def update_roles(id, [_ | _] = roles) do
    if Enum.all?(roles, &is_binary/1) do
      roles = roles |> Enum.map(&String.downcase/1) |> Enum.uniq()

      if Enum.all?(roles, &(&1 in @allowed_roles)) do
        was_driver? = driver?(id)

        with {:ok, profile} <- update_profile_fields(id, roles: roles, role: hd(roles)) do
          if not was_driver? and Enum.any?(roles, &(&1 in @driver_roles)), do: link_driver_ref(profile.id)
          {:ok, profile}
        end
      else
        {:error, :invalid_roles}
      end
    else
      {:error, :invalid_roles}
    end
  end

  def update_roles(_id, _roles), do: {:error, :invalid_roles}

  # Same rule as Udo.Referrals' role_of: the provider flag, or a driver/provider role.
  defp driver?(id) do
    with {:ok, uuid} <- cast_id(id),
         %AdminProfile{} = p <- Repo.get(AdminProfile, uuid) do
      p.is_provider == true or
        Enum.any?([p.role | p.roles || []], &(is_binary(&1) and String.downcase(&1) in @driver_roles))
    else
      _ -> false
    end
  end

  # Never breaks the role change: a failure is only logged.
  defp link_driver_ref(user_id) do
    Udo.Referrals.attach_driver_ref(user_id)
  rescue
    e -> Logger.error("[admin_users] attach_driver_ref failed user=#{user_id}: #{Exception.message(e)}")
  end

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
  Users with orders or chat messages can't be deleted (those rows need the user):
  returns `{:error, :has_linked_data}` and nothing is removed.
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
        {:ok, _} ->
          # Their selfie files in R2 (Udo.Orders.Selfie) go with the account.
          Udo.Orders.Selfie.delete_all(uuid)
          :ok
        {:error, _step, reason, _} -> {:error, reason}
      end
    else
      _ -> {:error, :not_found}
    end
  rescue
    e in Postgrex.Error ->
      case e.postgres do
        %{code: code} when code in [:not_null_violation, :foreign_key_violation] ->
          {:error, :has_linked_data}

        _ ->
          {:error, Exception.message(e)}
      end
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
