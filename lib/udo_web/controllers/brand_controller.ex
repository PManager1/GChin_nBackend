defmodule UdoWeb.BrandController do
  use UdoWeb, :controller
  import Ecto.Query, only: [limit: 2, offset: 2]

  alias Udo.Repo
  alias Udo.Brands.Brand

  # def index(conn, params) do
  #   page = parse_int(params["page"], 1)
  #   limit = parse_int(params["limit"], 10)
  #   offset = (page - 1) * limit

  #   brands =
  #     Brand
  #     |> limit(^limit)
  #     |> offset(^offset)
  #     |> Repo.all()

  #   json(conn, %{data: brands, page: page, limit: limit})
  # end

  def index(conn, params) do
  page = parse_int(params["page"], 1)
  limit = parse_int(params["limit"], 10)
  offset = (page - 1) * limit

  brands =
    Brand
    |> limit(^limit)
    |> offset(^offset)
    |> Repo.all()

  # Return the exact keys expected by SvelteKit
  json(conn, %{
    brands: brands,
    totalPages: 1,
    typeCounts: %{}
  })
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

def open(conn, %{"id" => id}) do
    # Handle brand open action tracking here if needed
    json(conn, %{success: true, id: id})
  end


  def personalize(conn, _params) do
    json(conn, %{data: []})
  end

  defp parse_int(val, default) when is_binary(val) do
    case Integer.parse(val) do
      {int, _} -> int
      :error -> default
    end
  end
  defp parse_int(_val, default), do: default
end
