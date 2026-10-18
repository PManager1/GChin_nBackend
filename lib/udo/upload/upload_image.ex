defmodule Udo.Upload.UploadImage do
  @moduledoc """
  Uploads images to Cloudflare R2 and returns their public URL.
  Also stores private files (chat voice messages) in a bucket with no public URL.

  Uses the Cloudflare REST API (same endpoint as `wrangler r2 object put`),
  so only CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID are needed, plus
  CLOUDFLARE_R2_BUCKET and CLOUDFLARE_R2_PUBLIC_URL. See config/runtime.exs.

  Files go in the "Brands" folder unless a folder name is given.
  """

  @default_folder "Brands"
  @api_base "https://api.cloudflare.com/client/v4"

  def default_folder, do: @default_folder

  @doc """
  Uploads one Plug.Upload. Returns {:ok, url} or {:error, reason}.
  The file's bytes are stored as-is (EXIF/GPS metadata is kept).

  Options:
    * `:filename` - object name without extension, e.g. "UDO-A1B2C3_1728135960123".
      Without it a "<ms>-<random>" name is generated.
    * `:allowed_types` - content types to accept, e.g. ["image/jpeg"]. Others give {:error, :unsupported_type}.
    * `:max_bytes` - larger files give {:error, :too_large}.
  """
  def upload(upload, folder \\ nil, opts \\ [])

  def upload(%Plug.Upload{content_type: "image/" <> _} = upload, folder, opts) do
    key = build_key(upload.filename, clean_folder(folder), opts[:filename])

    with :ok <- check_type(upload.content_type, opts[:allowed_types]),
         :ok <- check_size(upload.path, opts[:max_bytes]),
         {:ok, cfg} <- config(),
         {:ok, body} <- File.read(upload.path),
         :ok <- put_object(cfg, key, body, upload.content_type) do
      {:ok, public_url(cfg, key)}
    end
  end

  def upload(%Plug.Upload{}, _folder, _opts), do: {:error, :not_an_image}
  def upload(_, _folder, _opts), do: {:error, :no_file}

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
  Private files (chat voice messages): stored in `bucket`, which has public access off,
  so they're only reachable through our server. Same account and API token as images.
  Returns :ok or {:error, reason}.
  """
  def put_private(bucket, key, bytes, content_type) do
    with {:ok, cfg} <- private_config(bucket), do: put_object(cfg, key, bytes, content_type)
  end

  @doc "A private file's bytes: {:ok, binary}, {:error, :not_found}, or {:error, reason}."
  def get_private(bucket, key) do
    with {:ok, cfg} <- private_config(bucket) do
      case Req.get(
             object_url(cfg, key),
             Keyword.merge(
               [auth: {:bearer, cfg[:api_token]}, decode_body: false, retry: :transient],
               req_options()
             )
           ) do
        {:ok, %Req.Response{status: status, body: body}} when status in 200..299 -> {:ok, body}
        {:ok, %Req.Response{status: 404}} -> {:error, :not_found}
        {:ok, %Req.Response{status: status, body: body}} -> {:error, {:cloudflare, status, body}}
        {:error, exception} -> {:error, {:cloudflare, exception}}
      end
    end
  end

  @doc "Deletes a private file. A file that is already gone counts as deleted."
  def delete_private(bucket, key) do
    with {:ok, cfg} <- private_config(bucket), do: delete_object(cfg, key)
  end

  @doc """
  Every key in a private bucket that starts with `prefix` (e.g. "Selfie/<user_id>/"), following
  Cloudflare's pages. `{:ok, [key]}` or `{:error, reason}`.
  """
  def list_private(bucket, prefix) do
    with {:ok, cfg} <- private_config(bucket), do: list_page(cfg, prefix, nil, [])
  end

  defp list_page(cfg, prefix, cursor, acc) do
    params = [prefix: prefix, per_page: 1000] ++ if(cursor, do: [cursor: cursor], else: [])

    case Req.get(
           "#{@api_base}/accounts/#{cfg[:account_id]}/r2/buckets/#{cfg[:bucket]}/objects",
           Keyword.merge([auth: {:bearer, cfg[:api_token]}, params: params, retry: :transient], req_options())
         ) do
      {:ok, %Req.Response{status: status, body: %{"result" => objects} = body}} when status in 200..299 ->
        acc = acc ++ for(%{"key" => key} <- objects, do: key)

        case body["result_info"] do
          %{"cursor" => next, "is_truncated" => true} when is_binary(next) and next != "" -> list_page(cfg, prefix, next, acc)
          _ -> {:ok, acc}
        end

      {:ok, %Req.Response{status: status, body: resp_body}} ->
        {:error, {:cloudflare, status, resp_body}}

      {:error, exception} ->
        {:error, {:cloudflare, exception}}
    end
  end

  @doc "Checks an upload's type and size (`:allowed_types`, `:max_bytes`): :ok or {:error, reason}."
  def check_file(%Plug.Upload{content_type: "image/" <> _} = upload, opts) do
    with :ok <- check_type(upload.content_type, opts[:allowed_types]), do: check_size(upload.path, opts[:max_bytes])
  end

  def check_file(%Plug.Upload{}, _opts), do: {:error, :not_an_image}
  def check_file(_, _opts), do: {:error, :no_file}

  ## Delivery photos (private)
  #
  # A delivery photo shows someone's door, so with `config :udo, :delivery_photos, bucket:`
  # (CLOUDFLARE_R2_DELIVERY_BUCKET, public access off) it's stored privately. The order keeps
  # `<site>/api/v1/delivery_photos/<key>`; that link only opens with a signed token (10 minutes,
  # `signed_photo_url/1`), and only the order's customer, its driver and admins are given one.
  # Without the bucket set, delivery photos stay public as before. Old photos stay where they are.

  @photo_path "/api/v1/delivery_photos/"
  @photo_salt "delivery photo"
  @photo_link_s 600

  def delivery_bucket, do: Application.get_env(:udo, :delivery_photos, [])[:bucket]

  @doc "A delivery photo upload: private when the bucket is set (`{:ok, signed_url}`), else public."
  def upload_delivery_photo(upload, opts \\ [])

  def upload_delivery_photo(%Plug.Upload{content_type: "image/" <> _} = upload, opts) do
    case delivery_bucket() do
      bucket when is_binary(bucket) and bucket != "" ->
        key = build_key(upload.filename, "Deliveries", opts[:filename])

        with :ok <- check_type(upload.content_type, opts[:allowed_types]),
             :ok <- check_size(upload.path, opts[:max_bytes]),
             {:ok, body} <- File.read(upload.path),
             :ok <- put_private(bucket, key, body, upload.content_type) do
          {:ok, signed_photo_url(photo_url(key))}
        end

      _ ->
        upload(upload, "Deliveries", opts)
    end
  end

  def upload_delivery_photo(upload, opts), do: upload(upload, "Deliveries", opts)

  @doc "A delivery photo the driver can send with /deliver: ours (public R2, or the private link)."
  def delivery_photo?(url), do: r2_url?(url) or private_photo_key(url) != nil

  @doc "What the order keeps: the private link without its token (a public URL as is)."
  def stored_photo_url(url) do
    case private_photo_key(url) do
      nil -> url
      key -> photo_url(key)
    end
  end

  @doc "The link to give a viewer: a private photo gets a fresh 10-minute token; others as stored."
  def signed_photo_url(nil), do: nil

  def signed_photo_url(url) do
    case private_photo_key(url) do
      nil -> url
      key -> photo_url(key) <> "?" <> URI.encode_query(t: Phoenix.Token.sign(UdoWeb.Endpoint, @photo_salt, key))
    end
  end

  @doc """
  A 10-minute signed link to a private photo by its key. Worker selfies ("Selfie/...",
  Udo.Orders.Selfie) are shown this way on /a/selfie; the profile keeps only the key.
  """
  def signed_key_url(key) when is_binary(key),
    do: photo_url(key) <> "?" <> URI.encode_query(t: Phoenix.Token.sign(UdoWeb.Endpoint, @photo_salt, key))

  @doc "The photo's bytes when the token is for this key and still fresh (delivery photos and selfies)."
  def fetch_delivery_photo(key, token) do
    with {:ok, ^key} <- Phoenix.Token.verify(UdoWeb.Endpoint, @photo_salt, token, max_age: @photo_link_s),
         true <-
           (String.starts_with?(key, "Deliveries/") or String.starts_with?(key, "Selfie/")) and
             not String.contains?(key, "..") || {:error, :bad_key} do
      get_private(delivery_bucket(), key)
    else
      {:ok, _other_key} -> {:error, :bad_token}
      {:error, _} = error -> error
    end
  end

  defp photo_url(key), do: UdoWeb.Endpoint.url() <> @photo_path <> key

  # "<site>/api/v1/delivery_photos/Deliveries/x.jpeg?t=..." -> "Deliveries/x.jpeg"
  defp private_photo_key(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{path: @photo_path <> key} when key != "" ->
        if String.starts_with?(key, "Deliveries/") and not String.contains?(key, ".."), do: key

      _ ->
        nil
    end
  end

  defp private_photo_key(_url), do: nil

  @doc """
  Folder name from the client, made safe for an object key.
  Letters, digits, _, - and / only; no "..". Anything else falls back to "Brands".
  """
  def clean_folder(folder) when is_binary(folder) do
    folder = folder |> String.trim() |> String.trim("/")

    cond do
      folder == "" ->
        @default_folder

      String.contains?(folder, "..") ->
        @default_folder

      Regex.match?(~r{\A[A-Za-z0-9_\-/]+\z}, folder) and not String.contains?(folder, "//") ->
        folder

      true ->
        @default_folder
    end
  end

  def clean_folder(_), do: @default_folder

  @doc false
  # Object key: "<folder>/<name><ext>". The extension comes from the uploaded filename;
  # a given name keeps only letters, digits, _ and -.
  def build_key(filename, folder, name \\ nil) do
    ext = (filename || "") |> Path.extname() |> String.downcase()
    ext = if Regex.match?(~r/\A\.[a-z0-9]{1,5}\z/, ext), do: ext, else: ""

    name =
      case name && String.replace(name, ~r/[^A-Za-z0-9_\-]/, "") do
        empty when empty in [nil, ""] ->
          random = :crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)
          "#{System.os_time(:millisecond)}-#{random}"

        safe ->
          safe
      end

    "#{folder}/#{name}#{ext}"
  end

  defp check_type(_type, nil), do: :ok

  defp check_type(type, allowed),
    do: if(type in allowed, do: :ok, else: {:error, :unsupported_type})

  defp check_size(_path, nil), do: :ok

  defp check_size(path, max_bytes) do
    case File.stat(path) do
      {:ok, %{size: size}} when size > max_bytes -> {:error, :too_large}
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp put_object(cfg, key, body, content_type) do
    case Req.put(
           object_url(cfg, key),
           [
             auth: {:bearer, cfg[:api_token]},
             headers: [{"content-type", content_type}],
             body: body,
             retry: :transient
           ]
           |> Keyword.merge(req_options())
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
    case Req.delete(
           object_url(cfg, key),
           Keyword.merge([auth: {:bearer, cfg[:api_token]}, retry: :transient], req_options())
         ) do
      {:ok, %Req.Response{status: status}} when status in 200..299 or status == 404 ->
        :ok

      {:ok, %Req.Response{status: status, body: resp_body}} ->
        {:error, {:cloudflare, status, resp_body}}

      {:error, exception} ->
        {:error, {:cloudflare, exception}}
    end
  end

  # Tests stub Cloudflare with `Req.Test` via `config :udo, :r2_req_options`.
  defp req_options, do: Application.get_env(:udo, :r2_req_options, [])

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

  defp private_config(bucket) do
    cfg = Application.get_env(:udo, :cloudflare_r2, [])

    case for(k <- [:account_id, :api_token], cfg[k] in [nil, ""], do: k) ++
           if(bucket in [nil, ""], do: [:bucket], else: []) do
      [] -> {:ok, Keyword.put(cfg, :bucket, bucket)}
      missing -> {:error, {:not_configured, missing}}
    end
  end

  defp config do
    cfg = Application.get_env(:udo, :cloudflare_r2, [])

    case for(k <- [:account_id, :api_token, :bucket, :public_url], cfg[k] in [nil, ""], do: k) do
      [] -> {:ok, cfg}
      missing -> {:error, {:not_configured, missing}}
    end
  end
end
