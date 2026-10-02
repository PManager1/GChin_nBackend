defmodule Udo.Admin.AdminOrders do
  @moduledoc """
  Back-office context for viewing and managing every order in the system,
  regardless of which user placed it.

  Orders are joined to their brand (`brands.id == orders.brand_id`) and to the
  customer's profile and user rows (`profiles.id == users.id == orders.user_id`).
  """

  import Ecto.Query, warn: false
  alias Ecto.Multi
  alias Udo.Repo
  alias Udo.Accounts.User
  alias Udo.Admin.AdminProfile
  alias Udo.Brands.Brand
  alias Udo.Messages.Message
  alias Udo.Orders.Order

  @doc """
  Returns all orders (all users), newest first, with brand and customer info.
  """
  def list_orders do
    from(o in Order,
      left_join: b in Brand,
      on: b.id == o.brand_id,
      left_join: p in AdminProfile,
      on: p.id == o.user_id,
      left_join: u in User,
      on: u.id == o.user_id,
      order_by: [desc: o.inserted_at],
      select: %{
        order: o,
        brand_type: b.brand_type,
        brand_logo: b.logo_url,
        customer_first_name: p.first_name,
        customer_last_name: p.last_name,
        customer_name: p.name,
        customer_email: coalesce(p.email, u.email),
        customer_phone: u.phone
      }
    )
    |> Repo.all()
  end

  @doc """
  Permanently deletes an order and its chat messages in one transaction.
  """
  def delete_order(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Order{} <- Repo.get(Order, uuid) do
      Multi.new()
      |> Multi.delete_all(:messages, from(m in Message, where: m.order_id == ^uuid))
      |> Multi.delete_all(:order, from(o in Order, where: o.id == ^uuid))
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
end
