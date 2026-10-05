defmodule Udo.Orders do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.{Addresses, Geocoding}
  alias Udo.Orders.Order

  def list_user_orders(user_id) do
    Order
    |> where([o], o.user_id == ^user_id)
    |> order_by([o], desc: o.inserted_at)
    |> Repo.all()
  end

  # nil (404) for ids that aren't UUIDs, e.g. GET /orders/competitor-estimate from the app
  def get_user_order(user_id, order_id) do
    case Ecto.UUID.cast(order_id) do
      {:ok, id} ->
        Order
        |> where([o], o.user_id == ^user_id and o.id == ^id)
        |> Repo.one()

      :error ->
        nil
    end
  end

  @doc """
  Places an order. Steps run in this order, and it must stay this way:

    1. Service-area check on the delivery address (fails closed)
    2. Payment authorization (`opts[:authorize_payment]`, a no-op until payments land)
    3. Insert

  The address comes from the user's saved row (`attrs["address_id"]`, else their
  default address), never from coordinates in the request.
  """
  @spec create_order(map(), map(), keyword()) ::
          {:ok, Order.t()} | {:error, Ecto.Changeset.t() | Addresses.zone_error() | term()}
  def create_order(user, attrs, opts \\ []) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
    authorize_payment = Keyword.get(opts, :authorize_payment, fn _user, _attrs -> :ok end)

    with {:ok, location} <- check_delivery_address(user, attrs),
         attrs = put_delivery_location(attrs, location),
         # Payment authorization goes here: after the zone check, never before it.
         :ok <- authorize_payment.(user, attrs) do
      %Order{}
      |> Order.changeset(Map.put(attrs, "user_id", user.id))
      |> Repo.insert()
    end
  end

  @doc """
  Checks where an order would be delivered without placing it, so clients can
  validate before showing payment. Same resolution and errors as `create_order/3`.
  """
  @spec check_delivery_address(map(), map()) ::
          {:ok, %{address_id: String.t() | nil, lat: float(), lng: float()}}
          | {:error, Addresses.zone_error()}
  def check_delivery_address(user, attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    case saved_address(user.id, attrs["address_id"]) do
      %Udo.Address{} = address ->
        with {:ok, address} <- Addresses.check_saved_address(address) do
          {:ok, %{address_id: address.id, lat: address.latitude, lng: address.longitude}}
        end

      nil ->
        # Old app builds with no saved address: geocode the full address they sent.
        with {:ok, place} <- Geocoding.geocode_text(full_address(attrs["delivery_address"])),
             :ok <- Addresses.check_zone(place) do
          {:ok, %{address_id: nil, lat: place.lat, lng: place.lng}}
        end
    end
  end

  defp saved_address(user_id, address_id) when is_binary(address_id) and address_id != "" do
    Addresses.get_user_address(user_id, address_id) || Addresses.get_default_address(user_id)
  end

  defp saved_address(user_id, _address_id), do: Addresses.get_default_address(user_id)

  # Every part the client sent, never the street alone: a bare "123 Main St" could
  # geocode to any city. A street line with commas is already a full address.
  defp full_address(%{} = delivery) do
    street = delivery["street"] |> to_string() |> String.trim()

    rest =
      ~w(cityStateZip city state zip zipCode)
      |> Enum.map(&(delivery[&1] |> to_string() |> String.trim()))
      |> Enum.reject(&(&1 == ""))

    cond do
      rest != [] -> Enum.join([street | rest], ", ")
      String.contains?(street, ",") -> street
      true -> nil
    end
  end

  defp full_address(_delivery), do: nil

  # Server-resolved coordinates go on the order; anything the client sent is replaced.
  defp put_delivery_location(attrs, location) do
    delivery =
      case attrs["delivery_address"] do
        %{} = map -> Map.new(map, fn {k, v} -> {to_string(k), v} end)
        _ -> %{}
      end
      |> Map.drop(["lat", "lng"])
      |> Map.merge(%{
        "latitude" => location.lat,
        "longitude" => location.lng,
        "address_id" => location.address_id
      })

    Map.put(attrs, "delivery_address", delivery)
  end

  def update_order(%Order{} = order, attrs) do
    order
    |> Order.changeset(attrs)
    |> Repo.update()
  end
end
