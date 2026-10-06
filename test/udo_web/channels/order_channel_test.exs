defmodule UdoWeb.OrderChannelTest do
  use UdoWeb.ChannelCase

  import Udo.ChatFixtures, only: [user!: 0, user!: 2]
  import Udo.PickingFixtures

  alias Udo.Picking
  alias UdoWeb.UserSocket

  defp socket_for(user) do
    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, socket} = connect(UserSocket, %{}, connect_info: %{x_headers: [{"x-auth-token", token}]})
    socket
  end

  defp pick(order, worker, name, status) do
    item = line(order, name)
    Picking.update_item(order.id, worker, item["line_id"], %{"status" => status, "base_version" => item["version"]})
  end

  setup do
    customer = user!("Priya", "Customer")
    worker = provider!("Maria")
    order = order!(customer)
    {:ok, customer: customer, worker: worker, order: order}
  end

  test "the customer sees each pick live, with the shopper's first name and no last name", ctx do
    %{customer: customer, worker: worker, order: order} = ctx

    {:ok, reply, _socket} = subscribe_and_join(socket_for(customer), "order:#{order.id}", %{})
    assert reply.shopper_state == "none"
    assert reply.rev == 0

    {:ok, order} = Picking.claim(order.id, worker)
    assert_push "order_updated", %{shopper_state: "assigned", shopper: %{first_name: "Maria", initial: "M"}}

    {:ok, _} = pick(order, worker, "Milk", "found")
    assert_push "order_updated", %{rev: rev, items: items}
    assert rev == order.rev + 1
    assert Enum.find(items, &(&1["name"] == "Milk"))["pick_status"] == "found"
    # Customers don't get store details.
    refute Map.has_key?(hd(items), "aisle")

    # Exactly one frame per change.
    refute_push "order_updated", _
  end

  test "the shopper gets the worker view, and is cut off after giving the order back", ctx do
    %{worker: worker, order: order} = ctx
    {:ok, _} = Picking.claim(order.id, worker)

    {:ok, reply, socket} = subscribe_and_join(socket_for(worker), "order:#{order.id}", %{})
    assert Map.has_key?(reply, :customer)
    ref = push(socket, "ping", %{})
    assert_reply ref, :ok

    {:ok, _} = Picking.unclaim(order.id, worker)
    assert_push "access_ended", %{reason: "released"}
  end

  test "a previewing provider never gets customer details and is cut off when someone claims", ctx do
    %{worker: worker, order: order} = ctx

    {:ok, reply, _socket} = subscribe_and_join(socket_for(provider!("Other")), "order:#{order.id}", %{})
    refute Map.has_key?(reply, :customer)
    refute Map.has_key?(reply, :delivery_address)

    {:ok, _} = Picking.claim(order.id, worker)
    assert_push "access_ended", %{reason: "claimed"}
    refute_push "order_updated", _
  end

  test "strangers can't join", %{order: order} do
    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "order:#{order.id}", %{})

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "order:not-a-uuid", %{})
  end
end
