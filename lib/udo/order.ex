defmodule Udo.Orders do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Orders.Order

  def list_user_orders(user_id) do
    Order
    |> where([o], o.user_id == ^user_id)
    |> order_by([o], desc: o.inserted_at)
    |> Repo.all()
  end

  def get_user_order(user_id, order_id) do
    Order
    |> where([o], o.user_id == ^user_id and o.id == ^order_id)
    |> Repo.one()
  end

  def create_order(user, attrs) do
    %Order{}
    |> Order.changeset(Map.put(attrs, "user_id", user.id))
    |> Repo.insert()
  end

  def update_order(%Order{} = order, attrs) do
    order
    |> Order.changeset(attrs)
    |> Repo.update()
  end
end
