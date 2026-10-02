defmodule Udo.Upload.UploadImage do
  @moduledoc """
  Uploads images to Cloudflare R2 and returns their public URL.

  Uses the Cloudflare REST API (same endpoint as `wrangler r2 object put`),
  so only CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID are needed, plus
  CLOUDFLARE_R2_BUCKET and CLOUDFLARE_R2_PUBLIC_URL. See config/runtime.exs.

  Files go in the "Brands" folder unless a folder name is given.
  """

  @default_folder "Brands"
  @api_base "https://api.cloudflare.com/client/v4"

  def default_folder, do: @default_folder

  @doc "Uploads one Plug.Upload. Returns {:ok, url} or {:error, reason}."
  def upload(upload, folder \\ nil)

  def upload(%Plug.Upload{content_type: "image/" <> _} = upload, folder) do
    key = object_key(upload.filename, clean_folder(folder))

    with {:ok, cfg} <- config(),
         {:ok, body} <- File.read(upload.path),
         :ok <- put_object(cfg, key, body, upload.content_type) do
      {:ok, public_url(cfg, key)}
    end
  end

  def upload(%Plug.Upload{}, _folder), do: {:error, :not_an_image}
  def upload(_, _folder), do: {:error, :no_file}

  @doc "Uploads several files; stops at the first error. Returns {:ok, urls} or {:error, reason}."
  def upload_many(uploads, folder \\ nil) do
    uploads
    |> List.wrap()
    |> Enum.reduce_while({:ok, []}, fn upload, {:ok, urls} ->
      case upload(upload, folder) do
        {:ok, url} -> {:cont, {:ok, [url | urls]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, []} -> {:error, :no_file}
      {:ok, urls} -> {:ok, Enum.reverse(urls)}
      error -> error
    end
  end

  @doc """
  Folder name from the client, made safe for an object key.
  Letters, digits, _, - and / only; no "..". Anything else falls back to "Brands".
  """
  def clean_folder(folder) when is_binary(folder) do
    folder = folder |> String.trim() |> String.trim("/")

    cond do
      folder == "" -> @default_folder
      String.contains?(folder, "..") -> @default_folder
      Regex.match?(~r{\A[A-Za-z0-9_\-/]+\z}, folder) and not String.contains?(folder, "//") -> folder
      true -> @default_folder
    end
  end

  def clean_folder(_), do: @default_folder

  defp object_key(filename, folder) do
    ext = (filename || "") |> Path.extname() |> String.downcase()
    ext = if Regex.match?(~r/\A\.[a-z0-9]{1,5}\z/, ext), do: ext, else: ""
    random = :crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)

    "#{folder}/#{System.os_time(:millisecond)}-#{random}#{ext}"
  end

  defp put_object(cfg, key, body, content_type) do
    url = "#{@api_base}/accounts/#{cfg[:account_id]}/r2/buckets/#{cfg[:bucket]}/objects/#{key}"

    case Req.put(url,
           auth: {:bearer, cfg[:api_token]},
           headers: [{"content-type", content_type}],
           body: body,
           retry: :transient
         ) do
      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        :ok

      {:ok, %Req.Response{status: status, body: resp_body}} ->
        {:error, {:cloudflare, status, resp_body}}

      {:error, exception} ->
        {:error, {:cloudflare, exception}}
    end
  end

  defp public_url(cfg, key) do
    String.trim_trailing(cfg[:public_url], "/") <> "/" <> key
  end

  defp config do
    cfg = Application.get_env(:udo, :cloudflare_r2, [])

    case for(k <- [:account_id, :api_token, :bucket, :public_url], cfg[k] in [nil, ""], do: k) do
      [] -> {:ok, cfg}
      missing -> {:error, {:not_configured, missing}}
    end
  end
end
