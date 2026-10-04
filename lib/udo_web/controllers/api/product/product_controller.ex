defmodule UdoWeb.Admin.ProductController do
  use UdoWeb, :controller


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

def update(conn, %{"brand_id" => brand_id, "id" => id, "product" => product_params}) do
  case Udo.Products.update_brand_product(brand_id, id, product_params) do
    {:ok, _result} ->
      json(conn, %{status: "success"})

    {:error, reason} ->
      conn |> put_status(422) |> json(%{status: "error", message: inspect(reason)})
  end
end



end
