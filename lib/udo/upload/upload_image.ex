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
  Deletes the file behind a URL from our R2 bucket.
  Only URLs under CLOUDFLARE_R2_PUBLIC_URL are touched; anything else
  (e.g. old Google Cloud Storage images) returns {:error, :not_r2}.
  A file that is already gone counts as deleted.
  """
  def delete_url(url) do
    with {:ok, cfg} <- config(),
         {:ok, key} <- key_from_url(cfg, url) do
      delete_object(cfg, key)
    end
  end

  @doc "True if the URL points at a file in our R2 bucket."
  def r2_url?(url) do
    case config() do
      {:ok, cfg} -> match?({:ok, _}, key_from_url(cfg, url))
      _ -> false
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
    case Req.put(object_url(cfg, key),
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

  defp delete_object(cfg, key) do
    case Req.delete(object_url(cfg, key), auth: {:bearer, cfg[:api_token]}, retry: :transient) do
      {:ok, %Req.Response{status: status}} when status in 200..299 or status == 404 ->
        :ok

      {:ok, %Req.Response{status: status, body: resp_body}} ->
        {:error, {:cloudflare, status, resp_body}}

      {:error, exception} ->
        {:error, {:cloudflare, exception}}
    end
  end

  defp object_url(cfg, key) do
    "#{@api_base}/accounts/#{cfg[:account_id]}/r2/buckets/#{cfg[:bucket]}/objects/#{key}"
  end

  # "https://pub-xxx.r2.dev/Brands/123.png" -> {:ok, "Brands/123.png"}
  defp key_from_url(cfg, url) when is_binary(url) do
    prefix = String.trim_trailing(cfg[:public_url], "/") <> "/"

    case String.split(url, prefix, parts: 2) do
      ["", key] when key != "" ->
        if String.contains?(key, ".."), do: {:error, :not_r2}, else: {:ok, key}

      _ ->
        {:error, :not_r2}
    end
  end

  defp key_from_url(_cfg, _url), do: {:error, :not_r2}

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
