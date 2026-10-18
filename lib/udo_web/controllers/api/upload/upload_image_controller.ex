defmodule UdoWeb.UploadImageController do
  use UdoWeb, :controller

  alias Udo.Brands
  alias Udo.Repo
  alias Udo.Brands.Brand
  alias Udo.Upload.UploadImage
  alias UdoWeb.Api.UploadErrors

  # Every action accepts an optional "folder" form field.
  # Without it, images go in the "Brands" folder on Cloudflare R2.

  # Same limits as product photos (ProductController).
  @image_types ~w(image/jpeg image/png image/heic image/heif image/webp)
  @max_bytes 10_000_000

  # POST /api/v1/upload/image   form: image, folder (optional)
  # Uploads only; nothing is saved to the database. Signed-in users only (router :api_auth).
  # Delivery photos (folder "Deliveries") go to the private bucket when it's set: the URL that
  # comes back is a 10-minute signed link (the app can show it), and /deliver takes it as is.
  def create(conn, params) do
    opts = [allowed_types: @image_types, max_bytes: @max_bytes]

    result =
      if UploadImage.clean_folder(params["folder"]) == "Deliveries",
        do: UploadImage.upload_delivery_photo(params["image"], opts),
        else: UploadImage.upload(params["image"], params["folder"], opts)

    case result do
      {:ok, url} -> json(conn, %{url: url})
      {:error, reason} -> upload_error(conn, reason)
    end
  end

  # GET /api/v1/delivery_photos/*key?t=  (public route: the signed token is the permission)
  def delivery_photo(conn, %{"key" => parts} = params) do
    key = Enum.join(List.wrap(parts), "/")

    case UploadImage.fetch_delivery_photo(key, params["t"] || "") do
      {:ok, bytes} ->
        conn
        |> put_resp_content_type(MIME.from_path(key), nil)
        |> put_resp_header("cache-control", "private, max-age=600")
        |> send_resp(200, bytes)

      _ ->
        send_resp(conn, :not_found, "This photo link expired. Open the order again.")
    end
  end

  # POST /api/v1/admin/brands/:id/logo   form: image, folder (optional)
  def brand_logo(conn, params), do: brand_single_image(conn, params, :logo_url)

  # POST /api/v1/admin/brands/:id/banner   form: image, folder (optional)
  def brand_banner(conn, params), do: brand_single_image(conn, params, :banner_url)

  # POST /api/v1/admin/brands/:id/carousel   form: images (one or many), folder (optional)
  def brand_carousel(conn, %{"id" => id} = params) do
    with :ok <- brand_exists(id),
         {:ok, urls} <- UploadImage.upload_many(params["images"], params["folder"]),
         {:ok, brand} <- Brands.add_carousel_images(id, urls) do
      json(conn, %{urls: urls, brand: brand})
    else
      {:error, reason} -> upload_error(conn, reason)
    end
  end

  defp brand_single_image(conn, %{"id" => id} = params, field) do
    with :ok <- brand_exists(id),
         {:ok, url} <- UploadImage.upload(params["image"], params["folder"]),
         {:ok, brand} <- Brands.set_brand_image(id, field, url) do
      json(conn, %{url: url, brand: brand})
    else
      {:error, reason} -> upload_error(conn, reason)
    end
  end

  # Checked before uploading so we don't leave orphan files for unknown brands.
  defp brand_exists(id) do
    if Repo.get(Brand, id), do: :ok, else: {:error, :not_found}
  end

  defp upload_error(conn, :not_found),
    do: UploadErrors.error_json(conn, :not_found, "Brand not found")

  defp upload_error(conn, %Ecto.Changeset{} = changeset) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      error: "Invalid brand data",
      message: "Invalid brand data",
      details: changeset_errors(changeset)
    })
  end

  defp upload_error(conn, reason), do: UploadErrors.render(conn, reason)

  defp changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end
end
