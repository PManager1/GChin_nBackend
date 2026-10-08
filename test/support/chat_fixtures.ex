defmodule Udo.ChatFixtures do
  @moduledoc """
  Test helpers for chat messages and chat images: users, orders, image uploads,
  and a stubbed Cloudflare R2 (Req.Test, see `config :udo, :r2_req_options`).
  """
  import Ecto.Query, only: [from: 2]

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
  Stubs R2: every request is reported to the test as {:r2, method, key, body}.
  GETs answer with `files[key]` (404 when missing); everything else is answered 200.
  """
  def stub_r2!(files \\ %{}) do
    test = self()

    Req.Test.stub(Udo.Upload.UploadImage, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      key = conn.request_path |> String.split("/objects/", parts: 2) |> List.last()
      send(test, {:r2, conn.method, key, body})

      case {conn.method, files} do
        {"GET", %{^key => bytes}} -> Plug.Conn.send_resp(conn, 200, bytes)
        {"GET", _} -> Plug.Conn.send_resp(conn, 404, "")
        _ -> Req.Test.json(conn, %{success: true})
      end
    end)
  end

  @doc """
  A minimal .m4a (MP4 boxes ftyp, moov/mvhd, mdat) that says it lasts `duration_ms`.
  `moov_at_end: true` puts the index last, like Android's recorder; `audio_bytes` pads mdat.
  """
  def m4a_bytes(duration_ms, opts \\ []) do
    mvhd =
      box(
        "mvhd",
        <<0, 0::24, 0::32, 0::32, 1000::32, duration_ms::32>> <> :binary.copy(<<0>>, 80)
      )

    moov = box("moov", mvhd)
    ftyp = box("ftyp", "M4A " <> <<0::32>> <> "M4A isom")
    mdat = box("mdat", :binary.copy(<<1>>, Keyword.get(opts, :audio_bytes, 1000)))

    if opts[:moov_at_end], do: ftyp <> mdat <> moov, else: ftyp <> moov <> mdat
  end

  defp box(type, payload), do: <<byte_size(payload) + 8::32, type::binary, payload::binary>>

  @doc "A Plug.Upload of a voice message (see m4a_bytes/2)."
  def voice_upload(dir, bytes, content_type \\ "audio/mp4") do
    path = Path.join(dir, "#{System.unique_integer([:positive])}-voice.m4a")
    File.write!(path, bytes)
    %Plug.Upload{path: path, filename: "voice.m4a", content_type: content_type}
  end

  @doc "Inserts voice message rows straight into the table (for limits and retention)."
  def insert_voice!(order, sender, n, opts \\ []) do
    at = opts |> Keyword.get(:inserted_at, DateTime.utc_now()) |> DateTime.truncate(:second)

    rows =
      for _ <- 1..n do
        %{
          id: Ecto.UUID.generate(),
          order_id: order.id,
          sender_id: sender.id,
          sender_role: Keyword.get(opts, :role, "customer"),
          kind: "voice",
          audio_key: "voice/#{order.id}/#{Ecto.UUID.generate()}.m4a",
          duration_ms: Keyword.get(opts, :duration_ms, 5_000),
          size_bytes: 1_000,
          reported_at: opts[:reported_at],
          inserted_at: at,
          updated_at: at
        }
      end

    Repo.insert_all(Message, rows, returning: true) |> elem(1)
  end

  @doc "Gives the order a shopper (claimed), without going through Udo.Picking."
  def claim!(order, shopper) do
    {1, _} =
      Repo.update_all(from(o in Order, where: o.id == ^order.id), set: [shopper_id: shopper.id])

    Repo.get!(Order, order.id)
  end

  @doc "Ends the order (completed) `days_ago` days ago."
  def complete!(order, days_ago \\ 0) do
    at =
      DateTime.utc_now()
      |> DateTime.add(-days_ago * 86_400, :second)
      |> DateTime.truncate(:second)

    {1, _} =
      Repo.update_all(from(o in Order, where: o.id == ^order.id),
        set: [status: "completed", delivered_at: at]
      )

    Repo.get!(Order, order.id)
  end
end
