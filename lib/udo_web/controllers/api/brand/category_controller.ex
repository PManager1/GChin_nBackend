defmodule UdoWeb.Admin.CategoryController do
  use UdoWeb, :controller

  def index(conn, _params) do
    categories = Udo.Products.list_categories()
    json(conn, %{categories: Enum.map(categories, &%{id: &1.id, name: &1.name, parent_id: &1.parent_id})})
  end
end
