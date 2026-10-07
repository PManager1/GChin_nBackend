defmodule Udo.MessagesChatTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0, user!: 1]
  import Udo.PickingFixtures

  alias Udo.{Messages, Picking, Repo}
  alias Udo.Messages.Message
  alias Udo.Orders.Order

  setup do
    customer = user!("Casey")
    {:ok, customer: customer, order: order!(customer)}
  end

  defp say(order, user, body, role \\ "customer") do
    Messages.create_message(%{"order_id" => order.id, "sender_id" => user.id, "sender_role" => role, "body" => body})
  end

  test "first name only: the first word, nil when empty" do
    assert Messages.display_name(%Udo.Accounts.Profile{first_name: "Jay 650"}) == "Jay"
    assert Messages.display_name(%Udo.Accounts.Profile{first_name: "  "}) == nil
    assert Messages.display_name(nil) == nil
  end

  describe "access" do
    test "unclaimed: the customer and any provider; claimed: the customer and the shopper only", ctx do
      a = provider!("Ana")
      b = provider!("Bea")

      assert Messages.chat_role(ctx.customer, ctx.order) == "customer"
      assert Messages.chat_role(b, ctx.order) == "driver"
      assert Messages.chat_role(user!(), ctx.order) == nil

      {:ok, order} = Picking.claim(ctx.order.id, a)

      assert Messages.chat_role(a, order) == "driver"
      assert Messages.chat_role(b, order) == nil
      refute Messages.can_access_order?(b, order.id)
    end

    test "the inbox lists unclaimed orders and the provider's own, with unread counts", ctx do
      a = provider!("Ana")
      b = provider!("Bea")
      {:ok, _} = say(ctx.order, ctx.customer, "Hi")

      assert [%{order_id: id, unread_count: 1}] = Messages.list_threads(b)
      assert id == ctx.order.id

      {:ok, _} = Picking.claim(ctx.order.id, a)

      assert Messages.list_threads(b) == []
      assert [%{unread_count: 1}] = Messages.list_threads(a)
    end

    test "after a claim, chat events reach only the shopper's inbox", ctx do
      a = provider!("Ana")
      Phoenix.PubSub.subscribe(Udo.PubSub, "provider_messages")
      Phoenix.PubSub.subscribe(Udo.PubSub, "provider_messages:#{a.id}")

      {:ok, _} = say(ctx.order, ctx.customer, "before")
      assert_receive {:new_message, %Message{body: "before"}}

      {:ok, _} = Picking.claim(ctx.order.id, a)
      {:ok, _} = say(ctx.order, ctx.customer, "after")

      # Exactly once: on the shopper's own topic, not the shared one.
      assert_receive {:new_message, %Message{body: "after"}}
      refute_receive {:new_message, %Message{body: "after"}}, 50
    end
  end

  describe "push targets" do
    setup ctx do
      {:ok, shopper: provider!("Ana"), customer_msg: %Message{sender_id: ctx.customer.id, kind: "text"}}
    end

    test "an unclaimed order's customer message pushes nobody", ctx do
      assert Messages.push_target(ctx.customer_msg, ctx.order) == nil
    end

    test "after the claim, the customer's message pushes the shopper only", ctx do
      order = %{ctx.order | shopper_id: ctx.shopper.id}
      assert Messages.push_target(ctx.customer_msg, order) == {ctx.shopper.id, "pro"}
    end

    test "the shopper's message pushes the customer; system lines push nobody", ctx do
      order = %{ctx.order | shopper_id: ctx.shopper.id}
      assert Messages.push_target(%Message{sender_id: ctx.shopper.id, kind: "text"}, order) == {ctx.customer.id, "udo"}
      assert Messages.push_target(%Message{sender_id: ctx.shopper.id, kind: "system"}, order) == nil
    end
  end

  test "read state: unread counts the other side's messages; mark_read clears them and tells the chat", ctx do
    shopper = provider!("Ana")
    {:ok, _} = Picking.claim(ctx.order.id, shopper)
    {:ok, _} = say(ctx.order, shopper, "Found your milk", "driver")
    {:ok, _} = say(ctx.order, shopper, "Bread next", "driver")
    {:ok, _} = say(ctx.order, ctx.customer, "Thanks")

    assert Messages.unread_count(ctx.order.id, ctx.customer) == 2
    assert Messages.unread_count(ctx.order.id, shopper) == 1

    Messages.subscribe(ctx.order.id)
    assert Messages.mark_read(ctx.order.id, ctx.customer) == 2
    assert_receive {:read, %{reader_id: reader_id}}
    assert reader_id == ctx.customer.id

    assert Messages.unread_count(ctx.order.id, ctx.customer) == 0
    assert Messages.mark_read(ctx.order.id, ctx.customer) == 0
  end

  describe "after delivery or cancel" do
    test "read-only for a day, then hidden; posting is refused", ctx do
      delivered_at = ~U[2026-10-08 12:00:00Z]

      order =
        ctx.order
        |> Ecto.Changeset.change(status: "completed", delivered_at: delivered_at)
        |> Repo.update!()

      assert Messages.chat_state(order, DateTime.add(delivered_at, 3600)) == "read_only"
      assert Messages.chat_state(order, DateTime.add(delivered_at, 25 * 3600)) == "hidden"
      assert Messages.chat_state(ctx.order) == "open"

      assert say(order, ctx.customer, "Where is it?") == {:error, :chat_closed}
    end
  end
end
