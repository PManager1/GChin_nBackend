defmodule UdoWeb.Api.AddressController do
  @moduledoc """
  Address API for the mobile apps. All actions require :api_auth, which puts
  the logged-in user in conn.assigns.current_user.

  The app sends/receives camelCase (street, cityStateZip, gateCode, ...);
  to_attrs/1 converts incoming params to the schema's fields and
  AddressJSON converts back on the way out.
  """
  use UdoWeb, :controller

  alias Udo.Addresses
  alias UdoWeb.Api.ServiceAreaErrors

  # Mobile key => schema field.
  # latitude/longitude are still accepted but ignored: the server resolves
  # coordinates itself (placeId, else the street/cityStateZip text) and checks
  # them against the service area. Out-of-zone saves get a 422, see ServiceAreaErrors.
  @api_to_field %{
    "placeId" => "place_id",
    "gateCode" => "gate_code",
    "label" => "label",
    "addressType" => "address_type",
    "deliveryPreference" => "delivery_preference",
    "deliveryInstructions" => "instructions",
    "unitNumber" => "unit_number",
    "isGifting" => "is_gifting"
  }

  @doc "GET /api/addresses"
  def index(conn, _params) do
    addresses = Addresses.list_user_addresses(current_user_id(conn))
    render(conn, :index, addresses: addresses)
  end

  @doc "POST /api/addresses"
  def create(conn, params) do
    case Addresses.create_address(current_user_id(conn), to_attrs(params)) do
      {:ok, address} ->
        conn |> put_status(:created) |> render(:show, address: address)

      {:error, error} ->
        send_error(conn, error)
    end
  end

  @doc "PUT /api/addresses/:id"
  def update(conn, %{"id" => id} = params) do
    case Addresses.update_address(current_user_id(conn), id, to_attrs(params)) do
      {:ok, address} -> render(conn, :show, address: address)
      {:error, error} -> send_error(conn, error)
    end
  end

  @doc "PUT /api/addresses/:id/set-default"
  def set_default(conn, %{"id" => id}) do
    case Addresses.set_default_address(current_user_id(conn), id) do
      {:ok, address} -> render(conn, :show, address: address)
      {:error, error} -> send_error(conn, error)
    end
  end

  @doc "DELETE /api/addresses/:id"
  def delete(conn, %{"id" => id}) do
    case Addresses.delete_address(current_user_id(conn), id) do
      {:ok, _address} -> json(conn, %{message: "Address deleted successfully"})
      {:error, error} -> send_error(conn, error)
    end
  end

  defp current_user_id(conn), do: conn.assigns.current_user.id

  # street + cityStateZip become the single `display` line the web uses.
  defp to_attrs(params) do
    attrs =
      for {api_key, field} <- @api_to_field, Map.has_key?(params, api_key), into: %{} do
        {field, params[api_key]}
      end

    case build_display(params["street"], params["cityStateZip"]) do
      nil -> attrs
      display -> Map.put(attrs, "display", display)
    end
  end

  defp build_display(street, city_state_zip) do
    [street, city_state_zip]
    |> Enum.map(&(to_string(&1 || "") |> String.trim()))
    |> Enum.reject(&(&1 == ""))
    |> case do
      [] -> nil
      parts -> Enum.join(parts, ", ")
    end
  end

  defp send_error(conn, :not_found) do
    conn |> put_status(:not_found) |> json(%{error: "Address not found"})
  end

  defp send_error(conn, reason) when not is_struct(reason, Ecto.Changeset) do
    if ServiceAreaErrors.handles?(reason) do
      ServiceAreaErrors.render(conn, reason)
    else
      conn |> put_status(:unprocessable_entity) |> json(%{error: "Could not save address"})
    end
  end

  defp send_error(conn, %Ecto.Changeset{} = changeset) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Validation failed", details: translate_errors(changeset)})
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        to_string(Map.get(opts, String.to_existing_atom(key), key))
      end)
    end)
  end
end


# defmodule UdoWeb.Api.AddressController do
#   use UdoWeb, :controller

#   alias Udo.Address

#   @doc "GET /api/addresses — the current user's saved addresses."
#   @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
#   def index(conn, _params) do
#     user = conn.assigns[:current_user]
#     addresses = Address.list_user_addresses(user.id)
#     render(conn, :index, addresses: addresses)
#   end

#   @doc "POST /api/addresses — create a new address from the mobile modal payload."
#   @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
#   def create(conn, params) do
#     user = conn.assigns[:current_user]

#     case Address.create_address(user.id, params) do
#       {:ok, address} ->
#         conn |> put_status(:created) |> render(:show, address: address)

#       {:error, %Ecto.Changeset{} = changeset} ->
#         conn
#         |> put_status(:unprocessable_entity)
#         |> json(%{error: "Validation failed", details: translate_errors(changeset)})
#     end
#   end

#   @doc "PATCH /api/addresses/:id/default — make this address the user's default."
#   @spec set_default(Plug.Conn.t(), map()) :: Plug.Conn.t()
#   def set_default(conn, %{"id" => id}) do
#     user = conn.assigns[:current_user]

#     case Address.set_default_address(user.id, id) do
#       {:ok, address} ->
#         render(conn, :show, address: address)

#       {:error, :not_found} ->
#         conn
#         |> put_status(:not_found)
#         |> json(%{error: "Address not found"})

#       {:error, %Ecto.Changeset{} = changeset} ->
#         conn
#         |> put_status(:unprocessable_entity)
#         |> json(%{error: "Validation failed", details: translate_errors(changeset)})
#     end
#   end

#   defp translate_errors(changeset) do
#     Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
#       Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
#         to_string(Map.get(opts, String.to_existing_atom(key), key))
#       end)
#     end)
#   end
# end
