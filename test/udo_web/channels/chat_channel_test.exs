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

  # A stranger on a real order would hit provider?/1 (needs profiles.supabase_id, missing in the
  # test DB), so this covers the refusal with an order id that isn't theirs (unknown).
  test "can't join an order that isn't yours" do
    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "chat:order:#{Ecto.UUID.generate()}", %{})
  end
end
