defmodule Udo.Addresses do
  @moduledoc """
  Context module for managing user delivery addresses.
  Used by both the web address modal (LiveView) and the mobile API.
  """
  import Ecto.Query, warn: false

  alias Udo.Address
  alias Udo.Repo

  @spec list_user_addresses(Ecto.UUID.t()) :: [Address.t()]
  def list_user_addresses(user_id) do
    Address
    |> where([a], a.user_id == ^user_id)
    |> order_by([a], desc: a.is_default, desc: a.inserted_at)
    |> Repo.all()
  end

  @spec get_default_address(Ecto.UUID.t()) :: Address.t() | nil
  def get_default_address(user_id) do
    Address
    |> where([a], a.user_id == ^user_id and a.is_default == true)
    |> limit(1)
    |> Repo.one()
  end

  @doc """
  Gets one of the user's addresses. Returns nil if it doesn't exist, belongs to
  another user, or the id isn't a valid UUID (so bad ids give 404, not a crash).
  """
  @spec get_user_address(Ecto.UUID.t(), String.t()) :: Address.t() | nil
  def get_user_address(user_id, address_id) do
    case Ecto.UUID.cast(address_id) do
      {:ok, uuid} -> Repo.get_by(Address, id: uuid, user_id: user_id)
      :error -> nil
    end
  end

  @spec create_address(Ecto.UUID.t(), map()) ::
          {:ok, Address.t()} | {:error, Ecto.Changeset.t()}
  def create_address(user_id, attrs) do
    attrs = normalize_attrs(attrs)
    # If is_default isn't specified, automatically make the first saved address default
    requested_default? = truthy?(Map.get(attrs, "is_default"))
    make_default? = requested_default? or not has_addresses?(user_id)

    attrs =
      attrs
      |> Map.put("user_id", user_id)
      |> Map.put("is_default", make_default?)

    Repo.transaction(fn ->
      # 1. Flip any existing default address for this user to false
      if make_default?, do: clear_default_flags(user_id)

      # 2. Insert the new address
      %Address{}
      |> Address.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, address} -> address
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc "Updates one of the user's addresses. user_id and is_default can't be changed here."
  @spec update_address(Ecto.UUID.t(), String.t(), map()) ::
          {:ok, Address.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def update_address(user_id, address_id, attrs) do
    attrs = attrs |> normalize_attrs() |> Map.drop(["user_id", "is_default"])

    case get_user_address(user_id, address_id) do
      nil -> {:error, :not_found}
      address -> address |> Address.changeset(attrs) |> Repo.update()
    end
  end

  @spec delete_address(Ecto.UUID.t(), String.t()) ::
          {:ok, Address.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def delete_address(user_id, address_id) do
    case get_user_address(user_id, address_id) do
      nil -> {:error, :not_found}
      address -> Repo.delete(address)
    end
  end

  def set_default_address(user_id, address_id) do
    Repo.transaction(fn ->
      case get_user_address(user_id, address_id) do
        nil ->
          Repo.rollback(:not_found)

        address ->
          # 1. Clear default status from all existing user addresses
          clear_default_flags(user_id)

          # 2. Set this specific address as default
          address
          |> Address.changeset(%{"is_default" => true})
          |> Repo.update()
          |> case do
            {:ok, updated} -> updated
            {:error, changeset} -> Repo.rollback(changeset)
          end
      end
    end)
  end

  defp clear_default_flags(user_id) do
    Address
    |> where([a], a.user_id == ^user_id and a.is_default == true)
    |> Repo.update_all(set: [is_default: false])
  end

  defp has_addresses?(user_id) do
    Address
    |> where([a], a.user_id == ^user_id)
    |> Repo.exists?()
  end

  defp normalize_attrs(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  defp truthy?(true), do: true
  defp truthy?("true"), do: true
  defp truthy?(_), do: false


  def default_address_display(user_id) do
    case get_default_address(user_id) do
      nil -> nil
      address -> address.display
    end
  end

end
