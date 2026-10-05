defmodule Udo.MessagesImageTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures

  alias Udo.Messages
  alias Udo.Messages.Message

  @moduletag :tmp_dir

  setup do
    customer = user!()
    {:ok, customer: customer, order: order!(customer)}
  end

  describe "Message.changeset/2" do
    @base %{
      order_id: Ecto.UUID.generate(),
      sender_id: Ecto.UUID.generate(),
      sender_role: "customer"
    }

    test "accepts text, image, or both" do
      assert Message.changeset(%Message{}, Map.put(@base, :body, "hi")).valid?

      assert Message.changeset(%Message{}, Map.put(@base, :image_url, "https://r2.test/a.jpg")).valid?

      assert Message.changeset(
               %Message{},
               Map.merge(@base, %{body: "hi", image_url: "https://r2.test/a.jpg"})
             ).valid?
    end

    test "rejects a message with neither text nor image" do
      refute Message.changeset(%Message{}, @base).valid?
      refute Message.changeset(%Message{}, Map.put(@base, :body, "")).valid?
    end
  end

  describe "create_image_message/4" do
    test "uploads as messages/<order_number>_<ms>.<ext> and saves the message", ctx do
      %{customer: customer, order: order, tmp_dir: dir} = ctx
      stub_r2!()
      Messages.subscribe(order.id)

      attrs = %{
        "body" => "here",
        "sender_lat" => "38.8977",
        "sender_lng" => "-77.0365",
        "sender_accuracy_m" => "12"
      }

      assert {:ok, message, 1} =
               Messages.create_image_message(customer, order, image_upload(dir), attrs)

      assert_received {:r2, "PUT", key, _}
      assert key =~ ~r/\Amessages\/#{order.order_number}_\d{13}\.jpg\z/
      assert message.image_url == "https://r2.test/" <> key
      assert message.body == "here"
      assert message.sender_role == "customer"
      assert {message.sender_lat, message.sender_lng} == {38.8977, -77.0365}
      assert_received {:new_message, %Message{id: id}} when id == message.id
    end

    test "rejects the 101st image without uploading", %{
      customer: customer,
      order: order,
      tmp_dir: dir
    } do
      stub_r2!()
      insert_images!(order, customer, 100, DateTime.add(DateTime.utc_now(), -3600))

      assert {:error, :image_limit_reached} =
               Messages.create_image_message(customer, order, image_upload(dir))

      refute_received {:r2, _, _, _}
      assert Messages.count_images(order.id) == 100
    end

    test "rate limits 10 images per minute per sender", %{
      customer: customer,
      order: order,
      tmp_dir: dir
    } do
      stub_r2!()
      insert_images!(order, customer, 10)

      assert {:error, :rate_limited} =
               Messages.create_image_message(customer, order, image_upload(dir))

      refute_received {:r2, _, _, _}
    end
  end

  test "image-only messages preview as a photo in the inbox", %{customer: customer, order: order} do
    {:ok, message} =
      Messages.create_message(%{
        "order_id" => order.id,
        "sender_id" => customer.id,
        "sender_role" => "customer",
        "image_url" => "https://r2.test/messages/x.jpg"
      })

    assert Messages.thread_for_message(message).last_body == "📷 Photo"
    assert Messages.preview_body(%{body: "hi", image_url: "x"}) == "hi"
  end
end
