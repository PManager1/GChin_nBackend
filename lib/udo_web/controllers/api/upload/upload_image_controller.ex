defmodule UdoWeb.UploadImageController do
  use UdoWeb, :controller
  require Logger

  alias Udo.Brands
  alias Udo.Repo
  alias Udo.Brands.Brand
  alias Udo.Upload.UploadImage

  # Every action accepts an optional "folder" form field.
  # Without it, images go in the "Brands" folder on Cloudflare R2.

  # POST /api/v1/upload/image   form: image, folder (optional)
  # Uploads only; nothing is saved to the database.
  def create(conn, params) do
    case UploadImage.upload(params["image"], params["folder"]) do
      {:ok, url} -> json(conn, %{url: url})
      {:error, reason} -> upload_error(conn, reason)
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

  # Errors carry both "error" and "message": ImageUpload.svelte shows d.message.
  defp upload_error(conn, :not_found), do: error_json(conn, :not_found, "Brand not found")
  defp upload_error(conn, :no_file), do: error_json(conn, :bad_request, "No image file sent")
  defp upload_error(conn, :not_an_image), do: error_json(conn, :bad_request, "File is not an image")

  defp upload_error(conn, {:not_configured, missing}) do
    Logger.error("Cloudflare R2 is not configured, missing: #{inspect(missing)}")

    error_json(
      conn,
      :internal_server_error,
      "Image storage is not configured on the server (missing #{Enum.join(missing, ", ")}). " <>
        "Add CLOUDFLARE_R2_BUCKET and CLOUDFLARE_R2_PUBLIC_URL to udo3/.env and restart."
    )
  end

  defp upload_error(conn, %Ecto.Changeset{} = changeset) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Invalid brand data", message: "Invalid brand data", details: changeset_errors(changeset)})
  end

  defp upload_error(conn, reason) do
    Logger.error("Image upload to Cloudflare failed: #{inspect(reason)}")
    error_json(conn, :bad_gateway, "Image upload to Cloudflare failed")
  end

  defp error_json(conn, status, message) do
    conn |> put_status(status) |> json(%{error: message, message: message})
  end

  defp changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end
end
