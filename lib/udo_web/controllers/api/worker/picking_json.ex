defmodule UdoWeb.Api.PickingJSON do
  @moduledoc """
  An order as each side of live picking sees it. Used by the worker REST API
  and pushed over `UdoWeb.OrderChannel`. Money is two-decimal strings.

    * `:customer`: the order's owner. Items, totals, shopper first name, cancel rules.
    * `:worker`: the shopper holding the order. Adds store details per item and
      the customer's first name; the delivery address once picking is done.
    * `:preview`: any provider, before anyone claims it. No customer details.
  """

  alias Udo.{Money, Picking, Products, Repo}
  alias Udo.Orders.{Order, Status}

  @item_keys ~w(line_id product_id name qty unit_price line_total sold_by_weight unit image_url note
                pick_status quantity_picked weight weight_flag reason worker_note picked_at updated_at
                version substitute substitute_picked price_diff substitution_deadline decided_by decided_at)

  def order(%Order{} = order, role) when role in [:customer, :worker, :preview] do
    order
    |> base()
    |> Map.merge(extra(order, role))
    |> Map.put(:items, items(order, role))
  end

  defp base(order) do
    %{
      id: order.id,
      order_number: order.order_number,
      brand_id: order.brand_id,
      brand_name: order.brand_name,
      status: order.status,
      status_label: Status.label(order.status),
      rev: order.rev || 0,
      estimated_total: Money.to_string(order.estimated_total || order.total_amount),
      totals: Udo.Picking.Totals.snapshot(order),
      item_count: order.item_count,
      inserted_at: order.inserted_at,
      payment_status: order.payment_status,
      # Clients count replacement deadlines from the server's clock, not the phone's.
      server_now: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }
  end

  defp extra(order, :customer) do
    %{
      shopper_state: Picking.shopper_state(order),
      shopper: order.shopper_id && person(order.shopper_id),
      can_cancel: Picking.can_cancel?(order),
      cancel_route: Picking.cancel_route(order),
      chat: chat(order, order.user_id),
      # Proof of delivery (the no-photo reason is admin only, never sent to apps)
      delivery_photo_url: order.delivery_photo_url,
      delivery_proof_note: order.delivery_proof_note
    }
  end

  defp extra(order, :worker) do
    %{
      customer: person(order.user_id),
      # FIX: mock orders (fake address) send it right away so testers can try the drive.
      delivery_address:
        if((Status.rank(order.status) || 0) >= 3 or Udo.Orders.mock_order?(order), do: order.delivery_address),
      pickup: pickup(order),
      delivery_notes: order.delivery_notes,
      replacements_enabled: Picking.replacements_enabled?(),
      chat: chat(order, order.shopper_id),
      delivery_photo_url: order.delivery_photo_url,
      delivery_proof_note: order.delivery_proof_note
    }
  end

  defp extra(_order, :preview), do: %{}

  defp items(order, role) do
    items = Enum.map(order.items_snapshot || [], &Udo.Picking.Items.normalize/1)
    info = if role == :customer, do: %{}, else: Products.picking_info(order.brand_id, Enum.map(items, & &1["product_id"]))

    Enum.map(items, fn item ->
      view = Map.take(item, @item_keys)
      if role == :customer, do: view, else: Map.merge(view, store_details(info[item["product_id"]], item))
    end)
  end

  defp store_details(nil, item), do: %{"photos" => photos([item["image_url"]])}

  defp store_details(info, item) do
    %{
      "brand" => info.brand,
      "size" => size(info.unit_size, info.unit_of_measure),
      "aisle" => info.aisle,
      "upc" => info.upc,
      "photos" => photos([info.image_url || item["image_url"]] ++ urls(info.store_images) ++ urls(info.images))
    }
  end

  defp size(nil, _uom), do: nil
  defp size(amount, uom), do: String.trim("#{Decimal.normalize(amount) |> Decimal.to_string(:normal)} #{uom}")

  defp urls(nil), do: []
  defp urls(list), do: Enum.map(list, &(is_map(&1) && (&1["url"] || &1["image_url"])))

  defp photos(urls), do: urls |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()

  # Where the shopper picks up: the brand's location nearest the delivery spot (a store
  # address isn't private). FIX: save the chosen store location on the order at checkout
  # and use it here (a brand with two nearby stores could point to the wrong one).
  defp pickup(%Order{brand_id: brand_id} = order) do
    import Ecto.Query

    locations =
      from(l in Udo.Brands.BrandLocation,
        where: l.brand_id == ^brand_id and l.is_active == true and not is_nil(l.latitude) and not is_nil(l.longitude)
      )
      |> Repo.all()

    nearest =
      case order.delivery_address do
        %{"latitude" => lat, "longitude" => lng} when is_number(lat) and is_number(lng) ->
          Enum.min_by(locations, &Udo.Geofencing.haversine_miles(&1.latitude, &1.longitude, lat, lng), fn -> nil end)

        _ ->
          List.first(locations)
      end

    nearest &&
      %{
        name: order.brand_name,
        address: [nearest.address, nearest.city, nearest.state] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(", "),
        latitude: nearest.latitude,
        longitude: nearest.longitude
      }
  end

  # First name ("Jay 650" → "Jay") and initial only: never a last name or phone.
  defp person(user_id) do
    case Udo.Messages.display_name(Repo.get(Udo.Accounts.Profile, user_id)) do
      nil -> %{first_name: nil, initial: nil}
      first -> %{first_name: first, initial: String.first(first) |> String.upcase()}
    end
  end

  # The order chat as this viewer sees it: open / read_only / hidden, and their unread count.
  defp chat(_order, nil), do: nil

  defp chat(order, viewer_id) do
    %{state: Udo.Messages.chat_state(order), unread: Udo.Messages.unread_count(order.id, %{id: viewer_id})}
  end
end
