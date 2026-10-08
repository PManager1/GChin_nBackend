defmodule UdoWeb.Api.MessageControllerTest do
  use UdoWeb.ConnCase

  import Udo.ChatFixtures

  alias Udo.Accounts

  @moduletag :tmp_dir

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Accounts.generate_user_session_token(user))
  end

  setup %{conn: conn} do
    customer = user!()
    {:ok, conn: authed(conn, customer), customer: customer, order: order!(customer)}
  end

  describe "POST /api/v1/orders/:order_id/messages/image" do
    test "requires a token", %{order: order} do
      conn = post(build_conn(), "/api/v1/orders/#{order.id}/messages/image", %{})
      assert json_response(conn, 401)["message"] == "Not authenticated."
    end

    # A stranger on a real order would hit Messages.provider?/1, which reads profiles.supabase_id;
    # the test DB has no migration for that column yet, so this covers the 403 with an unknown order.
    test "is only for people in the chat", %{conn: conn, tmp_dir: dir} do
      conn =
        post(conn, "/api/v1/orders/#{Ecto.UUID.generate()}/messages/image", %{
          "image" => image_upload(dir)
        })

      assert json_response(conn, 403)
    end

    test "saves the image and returns the counts", %{conn: conn, order: order, tmp_dir: dir} do
      stub_r2!()

      body =
        conn
        |> post("/api/v1/orders/#{order.id}/messages/image", %{
          "image" => image_upload(dir),
          "body" => "  look "
        })
        |> json_response(201)

      assert body["data"]["image_url"] =~ "/messages/#{order.order_number}_"
      assert body["data"]["body"] == "look"
      refute Map.has_key?(body["data"], "sender_lat")
      assert body["meta"] == %{"image_count" => 1, "image_limit" => 100, "images_remaining" => 99}
    end

    test "returns 422 image_limit_reached at 100 images", ctx do
      %{conn: conn, customer: customer, order: order, tmp_dir: dir} = ctx
      insert_images!(order, customer, 100, DateTime.add(DateTime.utc_now(), -3600))

      body =
        conn
        |> post("/api/v1/orders/#{order.id}/messages/image", %{"image" => image_upload(dir)})
        |> json_response(422)

      assert body == %{
               "error" => "image_limit_reached",
               "message" =>
                 "You have reached the maximum limit of 100 images for this chat session."
             }
    end

    test "returns 400 without a file", %{conn: conn, order: order} do
      conn = post(conn, "/api/v1/orders/#{order.id}/messages/image", %{})
      assert json_response(conn, 400)["message"] == "No image file sent"
    end
  end

  describe "GET /api/v1/orders/:order_id/messages" do
    test "includes the image counts", %{conn: conn, customer: customer, order: order} do
      insert_images!(order, customer, 3)

      body = conn |> get("/api/v1/orders/#{order.id}/messages") |> json_response(200)
      assert length(body["data"]) == 3
      assert %{"image_count" => 3, "image_limit" => 100, "images_remaining" => 97} = body["meta"]
    end
  end

  describe "chat header names" do
    test "meta has both names and messages carry sender_name", %{conn: conn, order: order} do
      driver = user!("Dana", "Driver")

      Udo.Repo.insert!(%Udo.Accounts.Profile{
        id: order.user_id,
        first_name: "Casey",
        last_name: "Customer"
      })

      {:ok, _} =
        Udo.Messages.create_message(%{
          "order_id" => order.id,
          "sender_id" => driver.id,
          "sender_role" => "driver",
          "body" => "On my way"
        })

      body = conn |> get("/api/v1/orders/#{order.id}/messages") |> json_response(200)

      assert %{
               "customer_id" => customer_id,
               "customer_name" => "Casey",
               "driver_name" => "Dana",
               "order_number" => order_number
             } = body["meta"]

      assert customer_id == order.user_id
      assert order_number == order.order_number
      assert [%{"sender_name" => "Dana"}] = body["data"]
    end

    test "names are nil before anyone has a profile or a driver replied", %{
      conn: conn,
      order: order
    } do
      body = conn |> get("/api/v1/orders/#{order.id}/messages") |> json_response(200)
      assert %{"customer_name" => nil, "driver_name" => nil} = body["meta"]
    end
  end

  describe "POST /api/v1/orders/:order_id/messages" do
    test "a blank message is a 422, not a crash", %{conn: conn, order: order} do
      conn = post(conn, "/api/v1/orders/#{order.id}/messages", %{"body" => "   "})
      assert json_response(conn, 422)["errors"]["body"]
    end
  end

  describe "voice messages" do
    setup %{customer: customer, order: order} do
      shopper = user!("Sam")
      {:ok, shopper: shopper, order: claim!(order, shopper)}
    end

    test "POST .../messages/voice saves it and returns audio metadata, never the R2 key", ctx do
      stub_r2!()

      body =
        ctx.conn
        |> post("/api/v1/orders/#{ctx.order.id}/messages/voice", %{
          "audio" => voice_upload(ctx.tmp_dir, m4a_bytes(4_000)),
          "duration_ms" => "4000"
        })
        |> json_response(201)

      assert %{"kind" => "voice", "audio" => %{"duration_ms" => 4_000, "expired" => false}} = body["data"]
      assert body["data"]["body"] =~ "update the app"
      refute inspect(body) =~ "voice/"
    end

    test "limit errors carry their code", ctx do
      stub_r2!()
      insert_voice!(ctx.order, ctx.customer, 1)

      body =
        ctx.conn
        |> post("/api/v1/orders/#{ctx.order.id}/messages/voice", %{
          "audio" => voice_upload(ctx.tmp_dir, m4a_bytes(4_000)),
          "duration_ms" => "4000"
        })
        |> json_response(429)

      assert body["error"] == "rate_limited"

      order = complete!(ctx.order)

      body =
        ctx.conn
        |> post("/api/v1/orders/#{order.id}/messages/voice", %{
          "audio" => voice_upload(ctx.tmp_dir, m4a_bytes(4_000))
        })
        |> json_response(422)

      assert body["error"] == "chat_closed"
    end

    test "GET /messages/:id/audio serves the file with range support", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")
      stub_r2!(%{message.audio_key => "0123456789"})

      conn = get(ctx.conn, "/api/v1/messages/#{message.id}/audio")
      assert conn.status == 200
      assert conn.resp_body == "0123456789"
      assert get_resp_header(conn, "accept-ranges") == ["bytes"]
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "audio/mp4"

      conn = ctx.conn |> put_req_header("range", "bytes=0-1") |> get("/api/v1/messages/#{message.id}/audio")
      assert conn.status == 206
      assert conn.resp_body == "01"
      assert get_resp_header(conn, "content-range") == ["bytes 0-1/10"]

      conn = ctx.conn |> put_req_header("range", "bytes=-3") |> get("/api/v1/messages/#{message.id}/audio")
      assert {conn.status, conn.resp_body} == {206, "789"}

      conn = ctx.conn |> put_req_header("range", "bytes=8-") |> get("/api/v1/messages/#{message.id}/audio")
      assert {conn.status, conn.resp_body} == {206, "89"}

      conn = ctx.conn |> put_req_header("range", "bytes=50-60") |> get("/api/v1/messages/#{message.id}/audio")
      assert conn.status == 416
      assert get_resp_header(conn, "content-range") == ["bytes */10"]
    end

    test "audio is only for people in the chat, and 410 once expired", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")
      stub_r2!(%{message.audio_key => "AUDIO"})

      stranger = authed(build_conn(), user!())
      assert stranger |> get("/api/v1/messages/#{message.id}/audio") |> json_response(404)

      complete!(ctx.order, 8)
      assert ctx.conn |> get("/api/v1/messages/#{message.id}/audio") |> json_response(410)
    end

    test "GET /chat/audio/:id (web) uses the browser session", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")
      stub_r2!(%{message.audio_key => "AUDIO"})

      assert build_conn() |> get("/chat/audio/#{message.id}") |> response(401)

      token = Accounts.generate_user_session_token(ctx.shopper)

      conn =
        build_conn()
        |> init_test_session(%{"user_token" => token})
        |> put_req_header("range", "bytes=0-1")
        |> get("/chat/audio/#{message.id}")

      assert {conn.status, conn.resp_body} == {206, "AU"}
    end

    test "played and report", ctx do
      [message] = insert_voice!(ctx.order, ctx.shopper, 1, role: "driver")

      assert %{"played_at" => played_at} =
               ctx.conn |> post("/api/v1/messages/#{message.id}/played") |> json_response(200)

      assert played_at
      assert ctx.conn |> post("/api/v1/messages/#{message.id}/report") |> json_response(200)
      assert Udo.Repo.get!(Udo.Messages.Message, message.id).reported_at
    end

    test "the message list tells the apps the chat state and voice settings", ctx do
      meta = ctx.conn |> get("/api/v1/orders/#{ctx.order.id}/messages") |> json_response(200) |> Map.get("meta")
      assert meta["chat_state"] == "open"
      assert meta["voice"] == %{"enabled" => true, "min_ms" => 1_000, "max_ms" => 60_000}
    end
  end
end
