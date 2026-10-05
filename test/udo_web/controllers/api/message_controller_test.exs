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
end
