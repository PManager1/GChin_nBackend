defmodule Udo.PickingFixtures do
  @moduledoc "Orders with real snapshot lines, and provider users, for live picking tests."

  import Ecto.Query

  alias Udo.Orders.Order
  alias Udo.Picking.Items
  alias Udo.Repo

  def provider!(first_name \\ "Maria") do
    user = Udo.ChatFixtures.user!(first_name, "Shopper")
    Repo.update_all(from(p in "profiles", where: p.id == type(^user.id, :binary_id)), set: [is_provider: true])
    user
  end

  def admin!(first_name \\ "Ada") do
    user = Udo.ChatFixtures.user!(first_name, "Admin")
    Repo.update_all(from(p in "profiles", where: p.id == type(^user.id, :binary_id)), set: [roles: ["admin"]])
    user
  end

  @doc """
  2 × Milk 3.49, 1 × Bread 1.25, 2 lb Bananas 0.59/lb (by weight).
  Subtotal 9.41, tax 0.75, fees 3.00 → total 13.16.
  """
  def order!(customer, extra \\ %{}) do
    items = [
      Items.new_line(%{"name" => "Milk", "price" => 3.49, "qty" => 2}),
      Items.new_line(%{"name" => "Bread", "price" => "1.25", "qty" => 1}),
      Items.new_line(%{"name" => "Bananas", "price" => "0.59", "qty" => 2}, %{sold_by_weight: true, unit: "lb"})
    ]

    %Order{}
    |> Order.changeset(
      Map.merge(
        %{
          user_id: customer.id,
          brand_id: "brand-1",
          brand_name: "Store",
          subtotal: "9.41",
          delivery_fee: "2.00",
          service_fee: "1.00",
          tax: "0.75",
          tip: "0.00",
          total_amount: "13.16",
          item_count: 5,
          delivery_address: %{"street" => "1 Main St"},
          items_snapshot: items,
          status: "confirmed"
        },
        extra
      )
    )
    |> Repo.insert!()
  end

  def line(order, name), do: Enum.find(order.items_snapshot, &(&1["name"] == name))
end
