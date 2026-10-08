defmodule Udo.MessagesVoiceTest do
  # Not async: one test turns the voice feature flag off.
  use Udo.DataCase

  import Udo.ChatFixtures
  import Ecto.Query, only: [from: 2]

  alias Udo.Messages
  alias Udo.Messages.Message
  alias Udo.Repo

  @moduletag :tmp_dir

  # Claimed orders only: a stranger on an unclaimed order would hit Messages.provider?/1,
  # which the test DB can't answer (see message_controller_test.exs).
  setup do
    customer = user!("Casey")
    shopper = user!("Sam")
    order = order!(customer) |> claim!(shopper)
    {:ok, customer: customer, shopper: shopper, order: order}
  end

  defp send_voice(user, order, dir, ms, opts \\ []) do
    bytes = Keyword.get_lazy(opts, :bytes, fn -> m4a_bytes(ms) end)
    upload = voice_upload(dir, bytes, Keyword.get(opts, :type, "audio/mp4"))

    Messages.create_voice_message(user, order, upload, %{
      "duration_ms" => Keyword.get(opts, :claimed, ms)
    })
  end

  describe "create_voice_message/4" do
    test "stores the file privately as voice/<order_id>/<uuid>.m4a and broadcasts it", ctx do
      %{customer: customer, order: order, tmp_dir: dir} = ctx
      stub_r2!()
      Messages.subscribe(order.id)

      assert {:ok, message} = send_voice(customer, order, dir, 5_000)

      assert_received {:r2, "PUT", key, _bytes}
      assert key =~ ~r/\Avoice\/#{order.id}\/[0-9a-f-]{36}\.m4a\z/
      assert message.audio_key == key
      assert %{kind: "voice", duration_ms: 5_000, sender_role: "customer", body: nil} = message
      assert message.size_bytes > 0
      assert_received {:new_message, %Message{id: id}} when id == message.id
    end

    test "reads the length when the index is at the end of the file (Android)", ctx do
      stub_r2!()
      bytes = m4a_bytes(12_000, moov_at_end: true)

      assert {:ok, %{duration_ms: 12_000}} =
               send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 12_000, bytes: bytes)
    end

    test "rejects a spoofed duration without uploading", ctx do
      stub_r2!()

      assert {:error, :invalid_audio} =
               send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000, claimed: 30_000)

      refute_received {:r2, _, _, _}
    end

    test "rejects too short, too long, too large, and non-audio files", ctx do
      %{customer: customer, order: order, tmp_dir: dir} = ctx
      stub_r2!()

      assert {:error, :too_short} = send_voice(customer, order, dir, 500)
      assert {:error, :too_long} = send_voice(customer, order, dir, 75_000)

      big = m4a_bytes(5_000, audio_bytes: 1_100_000)
      assert {:error, :too_large} = send_voice(customer, order, dir, 5_000, bytes: big)

      assert {:error, :invalid_audio} =
               send_voice(customer, order, dir, 5_000, type: "image/jpeg")

      assert {:error, :invalid_audio} =
               send_voice(customer, order, dir, 5_000, bytes: "not an mp4 file")

      refute_received {:r2, _, _, _}
    end

    test "is refused once the order ended", ctx do
      stub_r2!()
      order = complete!(ctx.order)
      assert {:error, :chat_closed} = send_voice(ctx.customer, order, ctx.tmp_dir, 5_000)
      refute_received {:r2, _, _, _}
    end

    test "is only for people in the chat", ctx do
      stub_r2!()
      assert {:error, :not_allowed} = send_voice(user!(), ctx.order, ctx.tmp_dir, 5_000)
    end

    test "rate limits: one every 2 seconds", ctx do
      stub_r2!()
      insert_voice!(ctx.order, ctx.customer, 1)
      assert {:error, :rate_limited} = send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000)
    end

    test "rate limits: 10 a minute", ctx do
      stub_r2!()

      insert_voice!(ctx.order, ctx.customer, 10,
        inserted_at: DateTime.add(DateTime.utc_now(), -30)
      )

      assert {:error, :rate_limited} = send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000)
    end

    test "limits 50 voice messages per order per sender", ctx do
      stub_r2!()

      insert_voice!(ctx.order, ctx.customer, 50,
        inserted_at: DateTime.add(DateTime.utc_now(), -3600)
      )

      assert {:error, :voice_limit_reached} =
               send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000)

      refute_received {:r2, _, _, _}

      # The other side still has their own allowance.
      assert {:ok, _} = send_voice(ctx.shopper, ctx.order, ctx.tmp_dir, 5_000)
    end

    test "limits total recorded audio per order per sender", ctx do
      stub_r2!()

      insert_voice!(ctx.order, ctx.customer, 1,
        inserted_at: DateTime.add(DateTime.utc_now(), -3600),
        duration_ms: 3_598_000
      )

      assert {:error, :voice_limit_reached} =
               send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000)
    end

    test "is refused when the feature flag is off", ctx do
      stub_r2!()
      config = Application.get_env(:udo, :voice_messages)
      Application.put_env(:udo, :voice_messages, Keyword.put(config, :enabled, false))
      on_exit(fn -> Application.put_env(:udo, :voice_messages, config) end)

      assert {:error, :voice_disabled} = send_voice(ctx.customer, ctx.order, ctx.tmp_dir, 5_000)
      refute Messages.voice_meta().enabled
    end
  end

  describe "fetch_voice/2" do
    test "returns the audio to people in the chat only", ctx do
      [message] = insert_voice!(ctx.order, ctx.customer, 1)
      stub_r2!(%{message.audio_key => "AUDIO"})

      assert {:ok, "AUDIO"} = Messages.fetch_voice(ctx.shopper, message.id)
      assert {:ok, "AUDIO"} = Messages.fetch_voice(ctx.customer, message.id)
      assert {:error, :not_found} = Messages.fetch_voice(user!(), message.id)
      assert {:error, :not_found} = Messages.fetch_voice(ctx.shopper, Ecto.UUID.generate())
    end

    test "expires 7 days after the order ended, but the file stays", ctx do
      [message] = insert_voice!(ctx.order, ctx.customer, 1)
      stub_r2!(%{message.audio_key => "AUDIO"})

      complete!(ctx.order, 6)
      assert {:ok, "AUDIO"} = Messages.fetch_voice(ctx.shopper, message.id)

      complete!(ctx.order, 8)
      assert {:error, :expired} = Messages.fetch_voice(ctx.shopper, message.id)
      assert Messages.delete_expired_voice() == 0
      refute_received {:r2, "DELETE", _, _}
    end
  end

  describe "mark_played/2" do
    test "the recipient sets played_at once and the chat hears it", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")
      Messages.subscribe(ctx.order.id)

      # The sender playing their own message changes nothing.
      assert {:ok, %{played_at: nil}} = Messages.mark_played(ctx.shopper, message.id)

      assert {:ok, %{played_at: %DateTime{} = at}} =
               Messages.mark_played(ctx.customer, message.id)

      assert_received {:played, %{message_id: id, at: ^at}} when id == message.id

      assert {:ok, %{played_at: ^at}} = Messages.mark_played(ctx.customer, message.id)
      assert {:error, :not_found} = Messages.mark_played(user!(), message.id)
    end
  end

  describe "report_message/2" do
    test "flags the other side's message", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")

      assert {:error, :not_found} = Messages.report_message(ctx.shopper, message.id)
      assert :ok = Messages.report_message(ctx.customer, message.id)

      reported = Repo.get!(Message, message.id)
      assert reported.reported_at
      assert reported.reported_by_id == ctx.customer.id
    end
  end

  describe "delete_expired_voice/1" do
    setup ctx do
      stub_r2!()
      old = DateTime.add(DateTime.utc_now(), -121 * 86_400)
      {:ok, old: old, order: ctx.order}
    end

    test "removes files 120 days after the order ended and keeps the row", ctx do
      [message] = insert_voice!(ctx.order, ctx.customer, 1, inserted_at: ctx.old)
      complete!(ctx.order, 121)

      assert Messages.delete_expired_voice() == 1
      assert_received {:r2, "DELETE", key, _}
      assert key == message.audio_key

      gone = Repo.get!(Message, message.id) |> Repo.preload(:order)
      assert gone.deleted_at
      assert Messages.voice_expired?(gone)
      assert Messages.delete_expired_voice() == 0
    end

    test "never removes an order's files once one of its messages was reported", ctx do
      insert_voice!(ctx.order, ctx.customer, 1, inserted_at: ctx.old)

      insert_voice!(ctx.order, ctx.shopper, 1,
        inserted_at: ctx.old,
        reported_at: DateTime.truncate(ctx.old, :second)
      )

      complete!(ctx.order, 121)

      assert Messages.delete_expired_voice() == 0
      refute_received {:r2, "DELETE", _, _}
    end

    test "never removes files of an order on evidence hold", ctx do
      insert_voice!(ctx.order, ctx.customer, 1, inserted_at: ctx.old)
      complete!(ctx.order, 121)

      Repo.update_all(
        from(o in Udo.Orders.Order, where: o.id == ^ctx.order.id),
        set: [evidence_hold: true]
      )

      assert Messages.delete_expired_voice() == 0
    end

    test "is run by the sweeper", ctx do
      insert_voice!(ctx.order, ctx.customer, 1, inserted_at: ctx.old)
      complete!(ctx.order, 121)

      assert %{voice: 0} = Udo.Picking.Sweeper.sweep(DateTime.utc_now(), orphans: false)

      assert %{voice: 1} =
               Udo.Picking.Sweeper.sweep(DateTime.utc_now(), orphans: false, voice: true)
    end
  end

  test "mp4_duration_ms/1 reads 32-bit and 64-bit sized boxes" do
    assert {:ok, 7_000} = Messages.mp4_duration_ms(m4a_bytes(7_000))

    <<size::32, "ftyp", payload::binary>> = m4a_bytes(7_000, moov_at_end: true)
    payload_len = size - 8
    <<ftyp::binary-size(^payload_len), rest::binary>> = payload
    large = <<1::32, "ftyp", payload_len + 16::64, ftyp::binary, rest::binary>>
    assert {:ok, 7_000} = Messages.mp4_duration_ms(large)

    assert {:error, :invalid_audio} = Messages.mp4_duration_ms("junk")
  end

  test "voice messages preview as a voice message and carry a fallback body for old apps", ctx do
    [message] = insert_voice!(ctx.order, ctx.customer, 1)
    message = Repo.preload(message, [:recipient, :order, sender: :profile])

    assert Messages.preview_body(message) == "🎤 Voice message"

    data = UdoWeb.Api.MessageJSON.show(%{message: message}).data
    assert data.kind == "voice"
    assert data.body =~ "update the app"
    assert data.audio == %{duration_ms: 5_000, size_bytes: 1_000, played_at: nil, expired: false}
    refute Map.has_key?(data, :audio_key)
  end
end
