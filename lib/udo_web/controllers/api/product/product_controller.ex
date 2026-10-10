defmodule UdoWeb.Admin.ProductController do
  use UdoWeb, :controller

  alias UdoWeb.Admin.ProductJSON


  # ?view=store: the shopper's shelf (available items only, no admin fields), for the iOS
  # grocery store page. Same items the web store shows. Without it: the admin list.
  def index(conn, %{"brand_id" => brand_id, "view" => "store"}) do
    aisles = Udo.Products.list_store_items_by_aisle(brand_id)
    render(conn, :store_index, brand_id: brand_id, aisles: aisles)
  end

  def index(conn, %{"brand_id" => brand_id}) do
    products = Udo.Products.list_brand_products(brand_id)
    render(conn, :index, brand_id: brand_id, products: products)
  end

  @spec upload_products(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def upload_products(conn, %{"brand_id" => brand_id} = params) do
    case Udo.Products.import_products(params, brand_id) do
      {:ok, count} ->
        json(conn, %{success: true, count: count})

      {:error, reason} ->
        conn
        |> put_status(422)
        |> json(%{success: false, error: inspect(reason)})
    end
  end

  def delete_all(conn, %{"brand_id" => brand_id}) do
    case Udo.Products.delete_brand_products(brand_id) do
      {:ok, summary} ->
        json(conn, Map.put(summary, :success, true))

      {:error, reason} ->
        conn
        |> put_status(422)
        |> json(%{success: false, error: inspect(reason)})
    end
  end


# def update(conn, %{"brand_id" => brand_id, "id" => id, "product" => product_params}) do
#     case Udo.Products.update_brand_product(brand_id, id, product_params) do
#       {:ok, _result} ->
#         conn
#         |> put_status(:ok)
#         |> json(%{status: "success", message: "Product updated successfully"})

#       {:error, reason} ->
#         conn
#         |> put_status(:unprocessable_entity)
#         |> json(%{status: "error", message: inspect(reason)})
#     end
#   end

  # PATCH /api/v1/admin/brands/:brand_id/products/:id   body: {"product": {...}} (SUS) or the fields at the top level (iOS)
  def update(conn, %{"brand_id" => brand_id, "id" => id} = params) do
    product_params = if is_map(params["product"]), do: params["product"], else: params

    case Udo.Products.update_brand_product(brand_id, id, product_params) do
      {:ok, item} ->
        json(conn, %{status: "success", item: ProductJSON.item(item)})

      {:error, :unknown_category} ->
        conn |> put_status(422) |> json(%{status: "error", message: "This store has no category with that name"})

      {:error, reason} ->
        conn |> put_status(422) |> json(%{status: "error", message: inspect(reason)})
    end
  end

  # POST /api/v1/admin/brands/:brand_id/products   body: {name, description, price, category, available}
  def create(conn, %{"brand_id" => brand_id} = params) do
    case Udo.Products.create_brand_product(brand_id, params) do
      {:ok, item} ->
        conn |> put_status(:created) |> json(%{item: ProductJSON.item(item)})

      {:error, :name_required} ->
        conn |> put_status(422) |> json(%{error: "Name is required"})

      {:error, :already_in_store} ->
        conn |> put_status(409) |> json(%{error: "An item with this name is already in this store"})

      {:error, reason} ->
        conn |> put_status(422) |> json(%{error: inspect(reason)})
    end
  end

  # PUT /api/v1/admin/brands/:brand_id/products/:id/images   body: {images: [{url, hidden}]} in display order.
  # Reorder / hide / delete in one call; images left out are deleted (and their R2 files if unused).
  def update_images(conn, %{"brand_id" => brand_id, "id" => id, "images" => entries}) when is_list(entries) do
    case Udo.Products.update_product_images(brand_id, id, entries) do
      {:ok, item} -> json(conn, %{item: ProductJSON.item(item)})
      {:error, :not_found} -> conn |> put_status(:not_found) |> json(%{error: "Product not found in this store"})
    end
  end

  def update_images(conn, _params),
    do: conn |> put_status(422) |> json(%{error: "images must be a list"})

  # DELETE /api/v1/admin/brands/:brand_id/products/:id
  # Removes the item from this store only; the master product and its images are kept.
  def delete(conn, %{"brand_id" => brand_id, "id" => id}) do
    case Udo.Products.delete_brand_product(brand_id, id) do
      {:ok, _} -> json(conn, %{success: true, id: id})
      {:error, :not_found} -> conn |> put_status(:not_found) |> json(%{error: "Product not found in this store"})
    end
  end

  @image_types ~w(image/jpeg image/png image/heic image/heif image/webp)

  # POST /api/v1/admin/brands/:brand_id/products/:id/image   form: image
  # Uploads to R2 at products/<brand-slug>/<product_id>_<ms>.<ext>, tags it "self_uploaded"
  # and makes it the product's primary image.
  def upload_image(conn, %{"brand_id" => brand_id, "id" => id} = params) do
    with %Udo.Brands.Brand{} = brand <- Udo.Repo.get(Udo.Brands.Brand, brand_id),
         %{} <- Udo.Products.get_brand_product(brand_id, id),
         folder = "products/" <> (Udo.Products.slug(brand.name) |> String.replace("_", "-")),
         filename = "#{id}_#{System.os_time(:millisecond)}",
         {:ok, url} <-
           Udo.Upload.UploadImage.upload(params["image"], folder,
             filename: filename,
             allowed_types: @image_types,
             max_bytes: 10_000_000
           ),
         {:ok, item} <- Udo.Products.add_product_image(brand_id, id, url, "self_uploaded") do
      json(conn, %{url: url, item: ProductJSON.item(item)})
    else
      nil -> conn |> put_status(:not_found) |> json(%{error: "Brand or product not found"})
      {:error, :not_found} -> conn |> put_status(:not_found) |> json(%{error: "Product not found"})
      {:error, reason} -> UdoWeb.Api.UploadErrors.render(conn, reason)
    end
  end

  # PUT /api/v1/admin/brands/:brand_id/products/:id/primary-image   body: {url}
  def set_primary_image(conn, %{"brand_id" => brand_id, "id" => id, "url" => url}) when is_binary(url) do
    case Udo.Products.set_primary_image(brand_id, id, url) do
      {:ok, item} -> json(conn, %{item: ProductJSON.item(item)})
      {:error, :not_found} -> conn |> put_status(:not_found) |> json(%{error: "Image not found on this product"})
    end
  end

  def set_primary_image(conn, _params),
    do: conn |> put_status(422) |> json(%{error: "url is required"})



end
