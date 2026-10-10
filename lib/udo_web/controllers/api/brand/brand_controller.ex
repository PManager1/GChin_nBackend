defmodule UdoWeb.BrandController do
  use UdoWeb, :controller
  import Ecto.Query

  alias Udo.Repo
  alias Udo.Brands
  alias Udo.Brands.Brand

  def index(conn, params) do
    page = parse_int(params["page"], 1)
    limit = parse_int(params["limit"], 16)
    offset = (page - 1) * limit

    search = params["search"]
    type_param = params["type"]
    sort_by = params["sortBy"]

    query =
      Brand
      |> maybe_search(search)
      |> maybe_filter_type(type_param)

    query = maybe_sort(query, sort_by)

    total = Repo.aggregate(query, :count)
    total_pages = max(1, div(total + limit - 1, limit))

    brands =
      query
      |> limit(^limit)
      |> offset(^offset)
      |> Repo.all()

    type_counts =
      Brand
      |> maybe_filter_type(type_param)
      |> group_and_count()

    body = %{brands: brands, totalPages: total_pages, typeCounts: type_counts}

    # Page 1 also carries the "Recently used" brands for the IC Brands screen.
    body = if page == 1, do: Map.put(body, :recentBrands, recent_brands()), else: body

    json(conn, body)
  end

  # Brands opened last (POST /admin/brands/:id/open), newest first. Deleted brands drop out.
  defp recent_brands do
    ids = Udo.Personalize.recent_brand_ids()
    by_id = from(b in Brand, where: b.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})
    ids |> Enum.map(&by_id[&1]) |> Enum.reject(&is_nil/1)
  end

  defp maybe_search(queryable, nil), do: queryable
  defp maybe_search(queryable, ""), do: queryable
  defp maybe_search(queryable, search) do
    term = "%#{search}%"
    from b in queryable,
      where: ilike(b.name, ^term)
  end

  defp maybe_filter_type(queryable, nil), do: queryable
  defp maybe_filter_type(queryable, ""), do: queryable
  defp maybe_filter_type(queryable, types) do
    type_list = types |> String.split(",") |> Enum.map(&String.trim/1)
    from b in queryable, where: b.brand_type in ^type_list
  end

  defp maybe_sort(queryable, nil), do: queryable
  defp maybe_sort(queryable, "newest"), do: from(b in queryable, order_by: [desc: b.inserted_at])
  defp maybe_sort(queryable, "oldest"), do: from(b in queryable, order_by: [asc: b.inserted_at])
  defp maybe_sort(queryable, "recentlyModified"), do: from(b in queryable, order_by: [desc: b.updated_at])
  defp maybe_sort(queryable, _), do: queryable

  defp group_and_count(queryable) do
    queryable
    |> group_by([b], b.brand_type)
    |> select([b], {b.brand_type, count(b.id)})
    |> Repo.all()
    |> Enum.into(%{})
  end

  # GET /api/v1/brands?type=grocery&filterByActivePolygons=true&lat=..&lng=..&maxDistance=10
  # Used by the iOS home screen. Returns a plain JSON array (not {brands: [...]}).
  def public_index(conn, params) do
    brands =
      params
      |> Brands.list_public_brands()
      |> Enum.map(fn brand ->
        brand
        |> Brand.to_api()
        # Favorites aren't migrated yet; the app treats false as "not favorited".
        |> Map.put(:is_favorite, false)
      end)

    json(conn, brands)
  end

  # GET /api/v1/brands/sectioned?tag=pizza&type=restaurant&lat=..&lng=..&radius=25
  # Used by the iOS TagHome screen. Port of GetSectionedBrands from the Go backend.
  def sectioned(conn, params) do
    json(conn, %{sections: Brands.list_sectioned_brands(params)})
  end

  def menu_online(conn, %{"id" => _id}) do
    json(conn, %{online: true})
  end

  def show(conn, %{"id" => id}) do
    case Repo.get(Brand, id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Brand not found"})
      brand ->
        json(conn, brand)
    end
  end

  # POST /api/v1/admin/brands
  def create(conn, params) do
    attrs =
      params
      |> Brand.from_api()
      |> Map.put("id", Brand.new_id())
      |> Map.put_new("is_active", true)

    case %Brand{} |> Brand.changeset(attrs) |> Repo.insert() do
      {:ok, brand} ->
        conn
        |> put_status(:created)
        |> json(brand)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Invalid brand data", details: changeset_errors(changeset)})
    end
  end

  # PUT /api/v1/admin/brands/:id
  # Partial update: only the keys present in the body are changed (same as the Go UpdateBrand).
  def update(conn, %{"id" => id} = params) do
    case Repo.get(Brand, id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Brand not found"})

      brand ->
        attrs = Brand.from_api(params)

        case brand |> Brand.update_changeset(attrs) |> Repo.update() do
          {:ok, updated} ->
            # A replaced logo/banner or a dropped carousel image is removed from R2.
            Brands.delete_unused_images(brand, updated)
            json(conn, updated)

          {:error, changeset} ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{error: "Invalid brand data", details: changeset_errors(changeset)})
        end
    end
  end

  # DELETE /api/v1/admin/brands/:id
  # brand_locations rows are removed by the FK's on_delete: :delete_all.
  # The brand's R2 images (logo, banner, carousel) are deleted unless another brand uses them.
  def delete(conn, %{"id" => id}) do
    case Repo.get(Brand, id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Brand not found"})

      brand ->
        case Repo.delete(brand) do
          {:ok, _} ->
            # Runs after the delete, so the "still in use?" check only sees the remaining brands.
            Brands.delete_unused_images(brand, %Brand{})
            json(conn, %{success: true, id: id})

          {:error, changeset} ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{error: "Could not delete brand", details: changeset_errors(changeset)})
        end
    end
  end

  # POST /api/v1/admin/brands/:id/open — the IC and SUS-this brand pages call this when opened.
  # Saves the brand as recently used (shared personalize row, not per user).
  def open(conn, %{"id" => id}) do
    case Udo.Personalize.record_recent_brand(id) do
      {:ok, _} ->
        json(conn, %{success: true, id: id})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Could not save recent brand", details: changeset_errors(changeset)})
    end
  end

  # GET /api/v1/admin/brand-tags
  def brand_tags(conn, _params) do
    json(conn, Brands.list_brand_tags())
  end

  # DELETE /api/v1/admin/brands/:id/carousel  body: {"urls": [...]}
  # Removes the urls from the brand; files in our R2 bucket that no brand uses any more are deleted too.
  def delete_carousel(conn, %{"id" => id} = params) do
    urls = Enum.filter(List.wrap(params["urls"]), &is_binary/1)

    case Brands.remove_carousel_images(id, urls) do
      {:ok, removed} ->
        json(conn, %{removed: removed})

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Brand not found"})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Invalid brand data", details: changeset_errors(changeset)})
    end
  end

  def personalize(conn, _params) do
    json(conn, Udo.Personalize.get())
  end

  # Body is a partial prefs object, e.g. %{"adminBrands" => %{"sortBy" => "oldest", ...}}
  def update_personalize(conn, _params) do
    case Udo.Personalize.update(conn.body_params) do
      {:ok, _row} ->
        json(conn, %{success: true})

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Invalid personalize data", details: changeset_errors(changeset)})
    end
  end

  defp changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end

  defp parse_int(val, default) when is_binary(val) do
    case Integer.parse(val) do
      {int, _} -> int
      :error -> default
    end
  end
  defp parse_int(_val, default), do: default
end


# defmodule UdoWeb.BrandController do
#   use UdoWeb, :controller
#   import Ecto.Query

#   alias Udo.Repo
#   alias Udo.Brands.Brand

#   def index(conn, params) do
#     page = parse_int(params["page"], 1)
#     limit = parse_int(params["limit"], 16)
#     offset = (page - 1) * limit

#     search = params["search"]
#     type_param = params["type"]
#     sort_by = params["sortBy"]

#     query =
#       Brand
#       |> maybe_search(search)
#       |> maybe_filter_type(type_param)

#     query = maybe_sort(query, sort_by)

#     total = Repo.aggregate(query, :count)
#     total_pages = max(1, div(total, limit))

#     brands =
#       query
#       |> limit(^limit)
#       |> offset(^offset)
#       |> Repo.all()

#     type_counts =
#       Brand
#       |> maybe_filter_type(type_param)
#       |> group_and_count()

#     json(conn, %{
#       brands: brands,
#       totalPages: total_pages,
#       typeCounts: type_counts
#     })
#   end

#   defp maybe_search(queryable, nil), do: queryable
#   defp maybe_search(queryable, ""), do: queryable
#   defp maybe_search(queryable, search) do
#     term = "%#{search}%"
#     from b in queryable,
#       where: ilike(b.name, ^term)
#   end

#   defp maybe_filter_type(queryable, nil), do: queryable
#   defp maybe_filter_type(queryable, ""), do: queryable
#   defp maybe_filter_type(queryable, types) do
#     type_list = types |> String.split(",") |> Enum.map(&String.trim/1)
#     from b in queryable, where: b.brand_type in ^type_list
#   end

#   defp maybe_sort(queryable, nil), do: queryable
#   defp maybe_sort(queryable, "newest"), do: from b in queryable, order_by: [desc: b.inserted_at]
#   defp maybe_sort(queryable, "oldest"), do: from b in queryable, order_by: [asc: b.inserted_at]
#   defp maybe_sort(queryable, "recentlyModified"), do: from b in queryable, order_by: [desc: b.updated_at]
#   defp maybe_sort(queryable, _), do: queryable

#   defp group_and_count(queryable) do
#     queryable
#     |> group_by([b], b.brand_type)
#     |> select([b], {b.brand_type, count(b.id)})
#     |> Repo.all()
#     |> Enum.into(%{})
#   end

#   def menu_online(conn, %{"id" => _id}) do
#     json(conn, %{online: true})
#   end

#   def show(conn, %{"id" => id}) do
#     case Repo.get(Brand, id) do
#       nil ->
#         conn
#         |> put_status(:not_found)
#         |> json(%{error: "Brand not found"})
#       brand ->
#         json(conn, brand)
#     end
#   end

#   # PUT /api/v1/admin/brands/:id
#   # Partial update: only the keys present in the body are changed (same as the Go UpdateBrand).
#   def update(conn, %{"id" => id} = params) do
#     case Repo.get(Brand, id) do
#       nil ->
#         conn
#         |> put_status(:not_found)
#         |> json(%{error: "Brand not found"})

#       brand ->
#         attrs = Brand.from_api(params)

#         case brand |> Brand.update_changeset(attrs) |> Repo.update() do
#           {:ok, updated} ->
#             json(conn, updated)

#           {:error, changeset} ->
#             errors =
#               Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)

#             conn
#             |> put_status(:unprocessable_entity)
#             |> json(%{error: "Invalid brand data", details: errors})
#         end
#     end
#   end

#   def open(conn, %{"id" => id}) do
#     json(conn, %{success: true, id: id})
#   end

#   def personalize(conn, _params) do
#     json(conn, %{data: []})
#   end

#   defp parse_int(val, default) when is_binary(val) do
#     case Integer.parse(val) do
#       {int, _} -> int
#       :error -> default
#     end
#   end
#   defp parse_int(_val, default), do: default
# end









# defmodule UdoWeb.BrandController do
#   use UdoWeb, :controller
#   import Ecto.Query

#   alias Udo.Repo
#   alias Udo.Brands.Brand

#   def index(conn, params) do
#     page = parse_int(params["page"], 1)
#     limit = parse_int(params["limit"], 16)
#     offset = (page - 1) * limit

#     search = params["search"]
#     type_param = params["type"]
#     sort_by = params["sortBy"]

#     query =
#       Brand
#       |> maybe_search(search)
#       |> maybe_filter_type(type_param)

#     query = maybe_sort(query, sort_by)

#     total = Repo.aggregate(query, :count)
#     total_pages = max(1, div(total, limit))

#     brands =
#       query
#       |> limit(^limit)
#       |> offset(^offset)
#       |> Repo.all()

#     type_counts =
#       Brand
#       |> maybe_filter_type(type_param)
#       |> group_and_count()

#     json(conn, %{
#       brands: brands,
#       totalPages: total_pages,
#       typeCounts: type_counts
#     })
#   end

#   defp maybe_search(queryable, nil), do: queryable
#   defp maybe_search(queryable, ""), do: queryable
#   defp maybe_search(queryable, search) do
#     term = "%#{search}%"
#     from b in queryable,
#       where: ilike(b.name, ^term)
#   end

#   defp maybe_filter_type(queryable, nil), do: queryable
#   defp maybe_filter_type(queryable, ""), do: queryable
#   defp maybe_filter_type(queryable, types) do
#     type_list = types |> String.split(",") |> Enum.map(&String.trim/1)
#     from b in queryable, where: b.brand_type in ^type_list
#   end

#   defp maybe_sort(queryable, nil), do: queryable
#   defp maybe_sort(queryable, "newest"), do: from b in queryable, order_by: [desc: b.inserted_at]
#   defp maybe_sort(queryable, "oldest"), do: from b in queryable, order_by: [asc: b.inserted_at]
#   defp maybe_sort(queryable, "recentlyModified"), do: from b in queryable, order_by: [desc: b.updated_at]
#   defp maybe_sort(queryable, _), do: queryable

#   defp group_and_count(queryable) do
#     queryable
#     |> group_by([b], b.brand_type)
#     |> select([b], {b.brand_type, count(b.id)})
#     |> Repo.all()
#     |> Enum.into(%{})
#   end

#   def menu_online(conn, %{"id" => _id}) do
#     json(conn, %{online: true})
#   end

#   def show(conn, %{"id" => id}) do
#     case Repo.get(Brand, id) do
#       nil ->
#         conn
#         |> put_status(:not_found)
#         |> json(%{error: "Brand not found"})
#       brand ->
#         json(conn, brand)
#     end
#   end

#   def open(conn, %{"id" => id}) do
#     json(conn, %{success: true, id: id})
#   end

#   def personalize(conn, _params) do
#     json(conn, %{data: []})
#   end

#   defp parse_int(val, default) when is_binary(val) do
#     case Integer.parse(val) do
#       {int, _} -> int
#       :error -> default
#     end
#   end
#   defp parse_int(_val, default), do: default
# end
