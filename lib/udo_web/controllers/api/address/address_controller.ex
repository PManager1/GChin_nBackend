defmodule UdoWeb.Api.AddressController do
  use UdoWeb, :controller

  alias Udo.Address

  @doc "GET /api/addresses — the current user's saved addresses."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    user = conn.assigns[:current_user]
    addresses = Address.list_user_addresses(user.id)
    render(conn, :index, addresses: addresses)
  end

  @doc "POST /api/addresses — create a new address from the mobile modal payload."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    user = conn.assigns[:current_user]

    case Address.create_address(user.id, params) do
      {:ok, address} ->
        conn |> put_status(:created) |> render(:show, address: address)

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Validation failed", details: translate_errors(changeset)})
    end
  end

  @doc "PATCH /api/addresses/:id/default — make this address the user's default."
  @spec set_default(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def set_default(conn, %{"id" => id}) do
    user = conn.assigns[:current_user]

    case Address.set_default_address(user.id, id) do
      {:ok, address} ->
        render(conn, :show, address: address)

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Address not found"})

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "Validation failed", details: translate_errors(changeset)})
    end
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        to_string(Map.get(opts, String.to_existing_atom(key), key))
      end)
    end)
  end
end
