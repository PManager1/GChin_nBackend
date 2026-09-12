defmodule UdoWeb.Admin.ProductController do
  use UdoWeb, :controller


  def index(conn, %{"brand_id" => brand_id}) do
    products = Udo.Products.list_brand_products(brand_id)
    render(conn, :index, brand_id: brand_id, products: products)
  end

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
end


# defmodule UdoWeb.Admin.ProductController do
#   use UdoWeb, :controller

#   def upload_products(conn, %{"brand_id" => brand_id} = params) do
#     case Udo.Products.import_products(params, brand_id) do
#       {:ok, count} ->
#         json(conn, %{success: true, count: count})

#       {:error, reason} ->
#         conn
#         |> put_status(422)
#         |> json(%{success: false, error: inspect(reason)})
#     end
#   end

#   def index(conn, %{"brand_id" => brand_id}) do
#     products = Udo.Products.list_brand_products(brand_id)
#     json(conn, %{success: true, data: products})
#   end


# end
