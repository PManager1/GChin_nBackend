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
      left_join: w in AdminProfile,
      on: w.id == o.shopper_id,
      order_by: [desc: o.inserted_at],
      select: %{
        order: o,
        brand_type: b.brand_type,
        brand_logo: b.logo_url,
        customer_first_name: p.first_name,
        customer_last_name: p.last_name,
        customer_name: p.name,
        customer_email: coalesce(p.email, u.email),
        customer_phone: u.phone,
        worker_first_name: w.first_name,
        worker_last_name: w.last_name,
        worker_name: w.name
      }
    )
    |> Repo.all()
  end

  @doc """
  Permanently deletes an order and its chat messages in one transaction.

  Only for orders no shopper ever claimed, or ones that are finished
  (cancelled / completed). An order in progress must be cancelled first
  (`Udo.Picking.admin_cancel/2`): `{:error, :use_admin_cancel}`. An order with money records
  (the card was charged, or a worker payout exists) is never deleted:
  `{:error, :has_money_records}`. Mock orders have neither.
  """
  def delete_order(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Order{} = order <- Repo.get(Order, uuid),
         :ok <- deletable(order) do
      Multi.new()
      |> Multi.delete_all(:messages, from(m in Message, where: m.order_id == ^uuid))
      |> Multi.delete_all(:order, from(o in Order, where: o.id == ^uuid))
      |> Repo.transaction()
      |> case do
        {:ok, _} -> :ok
        {:error, _step, reason, _} -> {:error, reason}
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  rescue
    e in Postgrex.Error -> {:error, Exception.message(e)}
  end

  defp deletable(%Order{} = order) do
    cond do
      money_records?(order) -> {:error, :has_money_records}
      is_nil(order.claimed_at) or Udo.Orders.Status.terminal?(order.status) -> :ok
      true -> {:error, :use_admin_cancel}
    end
  end

  @doc "The card was charged (or refunded) or a worker payout exists: the order can't be deleted."
  def money_records?(%Order{} = order),
    do: order.payment_status in ["captured", "refunded"] or not is_nil(order.payout_status)
end
