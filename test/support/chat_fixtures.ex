defmodule Udo.ChatFixtures do
  @moduledoc """
  Test helpers for chat messages and chat images: users, orders, image uploads,
  and a stubbed Cloudflare R2 (Req.Test, see `config :udo, :r2_req_options`).
  """
  alias Udo.Accounts.User
  alias Udo.Messages.Message
  alias Udo.Orders.Order
  alias Udo.Repo

  def user!(first_name \\ nil, last_name \\ nil) do
    user =
      Repo.insert!(%User{
        id: Ecto.UUID.generate(),
        phone: "+1555#{System.unique_integer([:positive])}"
      })

    if first_name || last_name do
      Repo.insert!(%Udo.Accounts.Profile{
        id: user.id,
        first_name: first_name,
        last_name: last_name
      })
    end

    user
  end

  def order!(user) do
    %Order{}
    |> Order.changeset(%{
      user_id: user.id,
      brand_id: "brand-1",
      brand_name: "Test Brand",
      subtotal: 10,
      delivery_fee: 2,
      service_fee: 1,
      tax: 1,
      tip: 0,
      total_amount: 14,
      delivery_address: %{"line1" => "1 Main St"},
      items_snapshot: []
    })
    |> Repo.insert!()
  end

  @doc "Inserts `n` image messages straight into the table (fast way to fill a chat)."
  def insert_images!(order, sender, n, inserted_at \\ DateTime.utc_now()) do
    now = DateTime.truncate(inserted_at, :second)

    rows =
      for i <- 1..n do
        %{
          id: Ecto.UUID.generate(),
          order_id: order.id,
          sender_id: sender.id,
          sender_role: "customer",
          image_url: "https://r2.test/messages/#{order.order_number}_#{i}.jpg",
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(Message, rows)
  end

  @doc "A Plug.Upload backed by a temp file holding `bytes`."
  def image_upload(dir, bytes \\ "fake-jpeg-bytes", opts \\ []) do
    filename = Keyword.get(opts, :filename, "photo.JPG")
    path = Path.join(dir, "#{System.unique_integer([:positive])}-#{filename}")
    File.write!(path, bytes)

    %Plug.Upload{
      path: path,
      filename: filename,
      content_type: Keyword.get(opts, :content_type, "image/jpeg")
    }
  end

  @doc """
  Stubs R2: every request is answered 200 and reported to the test as
  {:r2, method, key, body}.
  """
  def stub_r2! do
    test = self()

    Req.Test.stub(Udo.Upload.UploadImage, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      key = conn.request_path |> String.split("/objects/", parts: 2) |> List.last()
      send(test, {:r2, conn.method, key, body})
      Req.Test.json(conn, %{success: true})
    end)
  end
end
