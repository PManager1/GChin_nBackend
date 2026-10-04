defmodule UdoWeb.Admin.MenuController do
  use UdoWeb, :controller

  # Saved menu for the SUS-this "Menu" tab: sections in order, unavailable items included.
  def show(conn, %{"brand_id" => brand_id}) do
    json(conn, %{brandId: brand_id, menu: Udo.Menus.list_menu(brand_id, all: true)})
  end

  # Replaces the whole menu (restaurants / local businesses only).
  def update(conn, %{"brand_id" => brand_id} = params) do
    case Udo.Menus.import_menu(brand_id, params) do
      {:ok, summary} ->
        json(conn, Map.put(summary, :success, true))

      {:error, reason} ->
        conn
        |> put_status(422)
        |> json(%{success: false, error: error_message(reason)})
    end
  end

  defp error_message(:not_a_food_store), do: "Menus can only be uploaded for restaurants and local businesses."
  defp error_message(:brand_not_found), do: "Brand not found."
  defp error_message(:empty_menu), do: "The file has no menu items to save."
  defp error_message(:missing_menu), do: "Expected a JSON body with a \"menu\" list."
  defp error_message(reason), do: inspect(reason)
end
