defmodule UdoWeb.Api.UploadErrors do
  @moduledoc """
  JSON errors for image uploads, shared by UploadImageController and MessageController.
  Errors carry both "error" and "message": ImageUpload.svelte shows d.message.
  """

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]
  require Logger

  def render(conn, :no_file), do: error_json(conn, :bad_request, "No image file sent")
  def render(conn, :not_an_image), do: error_json(conn, :bad_request, "File is not an image")

  def render(conn, :too_large),
    do:
      error_json(
        conn,
        :unprocessable_entity,
        "too_large",
        "This image is too large. Please choose a smaller photo."
      )

  def render(conn, :unsupported_type),
    do:
      error_json(
        conn,
        :unprocessable_entity,
        "unsupported_type",
        "Only JPEG, PNG, HEIC and WebP images can be sent."
      )

  def render(conn, {:not_configured, missing}) do
    Logger.error("Cloudflare R2 is not configured, missing: #{inspect(missing)}")

    error_json(
      conn,
      :internal_server_error,
      "Image storage is not configured on the server (missing #{Enum.join(missing, ", ")}). " <>
        "Add CLOUDFLARE_R2_BUCKET and CLOUDFLARE_R2_PUBLIC_URL to udo3/.env and restart."
    )
  end

  def render(conn, reason) do
    Logger.error("Image upload to Cloudflare failed: #{inspect(reason)}")
    error_json(conn, :bad_gateway, "Image upload to Cloudflare failed")
  end

  def error_json(conn, status, message), do: error_json(conn, status, message, message)

  def error_json(conn, status, error, message) do
    conn |> put_status(status) |> json(%{error: error, message: message})
  end
end
