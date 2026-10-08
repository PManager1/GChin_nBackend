defmodule UdoWeb.ChatChannelTest do
  # Not async: channel processes need the shared sandbox connection.
  use UdoWeb.ChannelCase

  import Udo.ChatFixtures

  alias Udo.Accounts
  alias Udo.Messages
  alias UdoWeb.UserSocket

  @moduletag :tmp_dir

  # Same as the apps: the session token in the x-auth-token header.
  defp socket_for(user) do
    token = Accounts.generate_user_session_token(user)

    {:ok, socket} =
      connect(UserSocket, %{}, connect_info: %{x_headers: [{"x-auth-token", token}]})

    socket
  end

  setup do
    customer = user!("Casey", "Customer")
    order = order!(customer)
    {:ok, _, socket} = subscribe_and_join(socket_for(customer), "chat:order:#{order.id}", %{})
    {:ok, customer: customer, order: order, socket: socket}
  end

  test "rejects a socket without a valid token" do
    assert :error =
             connect(UserSocket, %{}, connect_info: %{x_headers: [{"x-auth-token", "nope"}]})
  end

  test "customer text over the socket is saved and pushed back (IC/AC → server)", ctx do
    %{customer: customer, order: order, socket: socket} = ctx

    ref = push(socket, "send", %{"order_id" => order.id, "body" => "  On my way?  "})
    assert_reply ref, :ok, %{data: %{body: "On my way?", sender_role: "customer"}}

    assert_push "new_message", %{body: "On my way?", sender_id: sender_id}
    assert sender_id == customer.id
    assert [%{body: "On my way?"}] = Messages.list_messages(order.id)
  end

  test "a blank text is refused", %{order: order, socket: socket} do
    ref = push(socket, "send", %{"order_id" => order.id, "body" => "   "})
    assert_reply ref, :error, %{reason: "empty"}
  end

  test "a provider's message reaches the customer live (IP/AP → IC/AC)", %{order: order} do
    driver = user!("Dana", "Driver")

    {:ok, _} =
      Messages.create_message(%{
        "order_id" => order.id,
        "sender_id" => driver.id,
        "sender_role" => "driver",
        "body" => "Picked up"
      })

    assert_push "new_message", %{body: "Picked up", sender_role: "driver", sender_name: "Dana"}
  end

  test "an uploaded image reaches the customer live with its URL", ctx do
    %{customer: customer, order: order, tmp_dir: dir} = ctx
    stub_r2!()

    {:ok, _message, 1} = Messages.create_image_message(customer, order, image_upload(dir))

    assert_push "new_message", %{body: nil, image_url: "https://r2.test/messages/" <> _}
  end

  describe "claims" do
    setup %{customer: customer} do
      order = Udo.PickingFixtures.order!(customer)
      {:ok, _, customer_socket} = subscribe_and_join(socket_for(customer), "chat:order:#{order.id}", %{})
      {:ok, order: order, customer_socket: customer_socket}
    end

    test "a provider with the chat open before the claim is dropped, and gets no later messages", ctx do
      shopper = Udo.PickingFixtures.provider!("Ana")
      other = Udo.PickingFixtures.provider!("Bea")

      {:ok, _, other_socket} = subscribe_and_join(socket_for(other), "chat:order:#{ctx.order.id}", %{})
      ref = Process.monitor(other_socket.channel_pid)

      {:ok, _} = Udo.Picking.claim(ctx.order.id, shopper)

      assert_push "access_ended", %{reason: "claimed"}
      assert_receive {:DOWN, ^ref, :process, _, _}

      {:ok, _} =
        Messages.create_message(%{
          "order_id" => ctx.order.id,
          "sender_id" => ctx.customer.id,
          "sender_role" => "customer",
          "body" => "Only for Ana"
        })

      # Once: the customer's own chat. Nothing for Bea.
      assert_push "new_message", %{body: "Only for Ana"}
      refute_push "new_message", %{body: "Only for Ana"}

      assert {:error, %{reason: "unauthorized"}} =
               subscribe_and_join(socket_for(other), "chat:order:#{ctx.order.id}", %{})
    end

    test "read receipts reach the other side", ctx do
      shopper = Udo.PickingFixtures.provider!("Ana")
      {:ok, _} = Udo.Picking.claim(ctx.order.id, shopper)

      {:ok, _} =
        Messages.create_message(%{"order_id" => ctx.order.id, "sender_id" => shopper.id, "sender_role" => "driver", "body" => "Hi"})

      assert_push "new_message", %{body: "Hi"}

      {:ok, _, shopper_socket} = subscribe_and_join(socket_for(shopper), "chat:order:#{ctx.order.id}", %{})
      _ = shopper_socket

      ref = push(ctx.customer_socket, "read", %{"order_id" => ctx.order.id})
      assert_reply ref, :ok, %{marked: 1}
      assert_push "read", %{reader_id: reader_id}
      assert reader_id == ctx.customer.id
    end
  end

  # A stranger on a real order would hit provider?/1 (needs profiles.supabase_id, missing in the
  # test DB), so this covers the refusal with an order id that isn't theirs (unknown).
  test "can't join an order that isn't yours" do
    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "chat:order:#{Ecto.UUID.generate()}", %{})
  end

  test "played and chat_closed reach the chat", ctx do
    %{customer: customer, order: order} = ctx
    Phoenix.PubSub.broadcast(Udo.PubSub, "order_messages:#{order.id}", {:played, %{order_id: order.id, message_id: "m1", at: "now"}})
    assert_push "played", %{message_id: "m1"}

    Messages.broadcast_closed(%{order | status: "completed", delivered_at: DateTime.utc_now()})
    assert_push "chat_closed", %{state: "read_only"}
    _ = customer
  end
end
