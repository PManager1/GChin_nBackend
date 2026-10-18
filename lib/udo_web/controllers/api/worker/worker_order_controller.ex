defmodule UdoWeb.Api.WorkerOrderController do
  @moduledoc """
  Worker (Pro app) side of live picking. Providers only.

    GET   /api/v1/worker/orders?scope=available|mine
    GET   /api/v1/worker/orders/:id
    POST  /api/v1/worker/orders/:id/claim
    POST  /api/v1/worker/orders/:id/unclaim
    PATCH /api/v1/worker/orders/:id/items/:line_id
    POST  /api/v1/worker/orders/:id/complete         (done picking: final total, card charged)
    POST  /api/v1/worker/orders/:id/start_delivery   (picked → on the way)
    POST  /api/v1/worker/orders/:id/deliver          (→ delivered)
    GET   /api/v1/worker/brands/:brand_id/products?q=   (substitute search)
    GET   /api/v1/worker/online                   (the Online switch: `{is_online, selfie_required}`)
    POST  /api/v1/worker/online  {is_online}      (online workers get offer pushes; 409 selfie_required)
    POST  /api/v1/worker/selfie  form: image      (Udo.Orders.Selfie; 429 rate_limited)
    GET   /api/v1/worker/offers/:id               (one offer, after a push tap; 409 offer_taken)
    POST  /api/v1/worker/offers/:id/decline       (✕ on the popup: no offer or push for it for 15 min; 204)
    POST  /api/v1/worker/offers/:id/route  {lat, lng}  (road lines for the popup map; 3 per offer, then 429)
    POST  /api/v1/worker/mock_order  {type}       (FIX: testers only, temporary)
    DELETE /api/v1/worker/mock_orders             (FIX: testers only, temporary)

  Every write answers with the whole order (worker view) so the app can
  replace its state; a conflict (409) carries the current order too.
  """
  use UdoWeb, :controller
  require Logger

  import Ecto.Query

  alias Udo.{Picking, Repo}
  alias Udo.Orders.{Order, Selfie, Status}
  alias UdoWeb.Api.PickingJSON

  plug :require_provider


  def index(conn, params) do
    me = conn.assigns.current_user

    {orders, role} =
      case params["scope"] do
        "mine" ->
          {Order |> where([o], o.shopper_id == ^me.id and o.status in ^Udo.Orders.busy_statuses()), :worker}

        _ ->
          # Only orders whose card is held (or that predate payments).
          {Order
           |> where([o], is_nil(o.shopper_id) and o.status in ~w(pending placed confirmed accepted))
           |> where([o], is_nil(o.payment_intent_id) or o.payment_status == "authorized"), :preview}
      end

    orders = orders |> order_by([o], desc: o.inserted_at) |> limit(50) |> Repo.all()
    # FIX: mock orders are listed only for testers.
    orders = if Udo.Admin.AdminUsers.tester?(me), do: orders, else: Enum.reject(orders, &Udo.Orders.mock_order?/1)
    json(conn, %{data: Enum.map(orders, &PickingJSON.order(&1, role))})
  end

  def show(conn, %{"id" => id}) do
    me = conn.assigns.current_user

    case get(id) do
      %Order{shopper_id: shopper_id} = order when shopper_id == me.id ->
        json(conn, %{data: PickingJSON.order(order, :worker)})

      %Order{shopper_id: nil} = order ->
        if Status.claimable?(order.status),
          do: json(conn, %{data: PickingJSON.order(order, :preview)}),
          else: not_found(conn)

      _ ->
        not_found(conn)
    end
  end

  def claim(conn, %{"id" => id}), do: reply(conn, id, Picking.claim(id, conn.assigns.current_user))

  def unclaim(conn, %{"id" => id}) do
    case Picking.unclaim(id, conn.assigns.current_user) do
      {:ok, order} -> json(conn, %{data: PickingJSON.order(order, :preview)})
      error -> reply(conn, id, error)
    end
  end

  def update_item(conn, %{"id" => id, "line_id" => line_id} = params) do
    reply(conn, id, Picking.update_item(id, conn.assigns.current_user, line_id, params))
  end

  def complete(conn, %{"id" => id}), do: reply(conn, id, Picking.complete(id, conn.assigns.current_user))

  def start_delivery(conn, %{"id" => id}), do: reply(conn, id, Picking.start_delivery(id, conn.assigns.current_user))

  # Body (IP builds with the photo step): proof: true, photo_url, note,
  # no_photo_reason, no_photo_details. Old builds send no body.
  def deliver(conn, %{"id" => id} = params) do
    proof = [
      proof: params["proof"],
      photo_url: params["photo_url"],
      note: params["note"],
      no_photo_reason: params["no_photo_reason"],
      no_photo_details: params["no_photo_details"]
    ]

    reply(conn, id, Picking.deliver(id, conn.assigns.current_user, proof))
  end

  def search_products(conn, %{"brand_id" => brand_id} = params) do
    json(conn, %{data: Udo.Products.search_store(brand_id, params["q"])})
  end

  # `selfie_required`: why the app must show the selfie screen now (an admin asked, or the
  # first selfie is missing), else null. Read on every app resume.
  def online(conn, _params) do
    me = conn.assigns.current_user.id
    json(conn, %{is_online: Udo.Orders.online?(me), selfie_required: Selfie.needed(me, :reconnect)})
  end

  # Going online can need a selfie first (Udo.Orders.Selfie): 409 and they stay offline.
  # A worker already online (the app re-sent it) is only stopped by a request, never by
  # "every time". Going offline always works.
  def set_online(conn, %{"is_online" => true}) do
    me = conn.assigns.current_user.id
    phase = if Udo.Orders.online?(me), do: :reconnect, else: :going_online

    case Selfie.needed(me, phase) do
      nil ->
        if phase == :going_online and Selfie.mode() == "every_time", do: Selfie.mark_used(me)
        :ok = Udo.Orders.set_online(me, true)
        link_driver_ref(me)
        json(conn, %{is_online: true})

      reason ->
        conn |> put_status(:conflict) |> json(%{error: "selfie_required", reason: reason, is_online: false})
    end
  end

  def set_online(conn, %{"is_online" => false}) do
    :ok = Udo.Orders.set_online(conn.assigns.current_user.id, false)
    json(conn, %{is_online: false})
  end

  def set_online(conn, _params),
    do: conn |> put_status(:unprocessable_entity) |> json(%{error: "is_online must be true or false"})

  # The selfie from the camera screen. The app then taps Go online again.
  def selfie(conn, params) do
    case Selfie.save(conn.assigns.current_user.id, params["image"]) do
      :ok -> json(conn, %{ok: true})
      {:error, :rate_limited} -> conn |> put_status(:too_many_requests) |> json(%{error: "rate_limited"})
      {:error, :not_configured} -> conn |> put_status(:service_unavailable) |> json(%{error: "selfie_storage_off"})
      {:error, reason} when reason in [:no_file, :not_an_image, :unsupported_type, :too_large] ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: to_string(reason)})

      {:error, reason} ->
        Logger.error("[worker] selfie upload failed: #{inspect(reason)}")
        conn |> put_status(:bad_gateway) |> json(%{error: "upload_failed"})
    end
  end

  # Links a driver to the restaurant whose card they scanned, if that hasn't happened yet
  # (e.g. the provider flag was set outside udo3). At most once a day per driver; a failure
  # is only logged, so going online always works.
  defp link_driver_ref(user_id) do
    Udo.Referrals.attach_driver_ref_daily(user_id)
  rescue
    e -> Logger.error("[worker] attach_driver_ref failed user=#{user_id}: #{Exception.message(e)}")
  end

  def offer(conn, %{"id" => id}) do
    case Udo.Orders.get_offer(id) do
      {:ok, offer} -> json(conn, %{data: offer})
      {:error, :offer_taken} -> conn |> put_status(:conflict) |> json(%{error: "offer_taken"})
      {:error, :not_found} -> not_found(conn)
    end
  end

  # ✕ on the popup. Always 204: an order that's gone or taken needs nothing more.
  def decline(conn, %{"id" => id}) do
    :ok = Udo.Orders.decline_offer(id, conn.assigns.current_user)
    send_resp(conn, :no_content, "")
  end

  # POST, so the worker's location is never in a URL. Bad or missing lat/lng = no driver line.
  def offer_route(conn, %{"id" => id} = params) do
    case Udo.Orders.offer_route(id, conn.assigns.current_user, phone_point(params)) do
      {:ok, route} -> json(conn, %{data: route})
      {:error, :offer_taken} -> conn |> put_status(:conflict) |> json(%{error: "offer_taken"})
      {:error, :not_online} -> conn |> put_status(:forbidden) |> json(%{error: "not_online"})
      {:error, :rate_limited} -> conn |> put_status(:too_many_requests) |> json(%{error: "rate_limited"})
      {:error, :not_found} -> not_found(conn)
    end
  end

  defp phone_point(%{"lat" => lat, "lng" => lng})
       when is_number(lat) and is_number(lng) and lat >= -90 and lat <= 90 and lng >= -180 and lng <= 180,
       do: {lat * 1.0, lng * 1.0}

  defp phone_point(_params), do: nil

  # FIX: temporary mock orders for testing offers (testers only). Remove before launch.
  def mock_order(conn, params) do
    me = conn.assigns.current_user

    cond do
      not Udo.Admin.AdminUsers.tester?(me) ->
        conn |> put_status(:forbidden) |> json(%{error: "testers_only"})

      true ->
        case Udo.Orders.create_mock_order(me, params["type"]) do
          {:ok, order} -> json(conn, %{data: Udo.Orders.offer(order)})
          {:error, :too_soon} -> conn |> put_status(:too_many_requests) |> json(%{error: "too_soon"})
          {:error, :no_store} -> conn |> put_status(:unprocessable_entity) |> json(%{error: "no_store"})
          {:error, _} -> conn |> put_status(:unprocessable_entity) |> json(%{error: "invalid_type"})
        end
    end
  end

  # FIX: temporary, with mock_order/2.
  def delete_mock_orders(conn, _params) do
    if Udo.Admin.AdminUsers.tester?(conn.assigns.current_user) do
      {:ok, count} = Udo.Orders.delete_mock_orders()
      json(conn, %{deleted: count})
    else
      conn |> put_status(:forbidden) |> json(%{error: "testers_only"})
    end
  end

  # MARK: helpers

  defp reply(conn, _id, {:ok, order}), do: json(conn, %{data: PickingJSON.order(order, :worker)})

  defp reply(conn, id, {:error, reason}) do
    {status, code} = error_status(reason)
    current = get(id)

    body =
      %{error: code}
      |> maybe_put(:line_ids, match?({:unfinished, _}, reason) && elem(reason, 1))
      |> maybe_put(:data, current && current.shopper_id == conn.assigns.current_user.id &&
           PickingJSON.order(current, :worker))

    conn |> put_status(status) |> json(body)
  end

  defp error_status(:not_found), do: {:not_found, "not_found"}
  defp error_status(:line_not_found), do: {:not_found, "line_not_found"}
  defp error_status(:not_your_order), do: {:forbidden, "not_your_order"}
  defp error_status(:claimed_by_other), do: {:conflict, "claimed_by_other"}
  defp error_status(:not_claimable), do: {:conflict, "not_claimable"}
  defp error_status(:busy), do: {:conflict, "busy"}
  defp error_status(:not_picking), do: {:conflict, "not_picking"}
  defp error_status(:use_admin_reassign), do: {:conflict, "use_admin_reassign"}
  defp error_status({:stale, _item}), do: {:conflict, "stale"}
  defp error_status({:decided, _item}), do: {:conflict, "customer_decided"}
  defp error_status(:invalid_quantity), do: {:unprocessable_entity, "invalid_quantity"}
  defp error_status(:weight_required), do: {:unprocessable_entity, "weight_required"}
  defp error_status(:weight_out_of_range), do: {:unprocessable_entity, "weight_out_of_range"}
  defp error_status(:invalid_status), do: {:unprocessable_entity, "invalid_status"}
  defp error_status(:over_authorization), do: {:unprocessable_entity, "over_authorization"}
  defp error_status(:replacements_off), do: {:unprocessable_entity, "replacements_off"}
  defp error_status(:invalid_substitute), do: {:unprocessable_entity, "invalid_substitute"}
  defp error_status(:payment_not_authorized), do: {:conflict, "payment_not_authorized"}
  defp error_status({:unfinished, _line_ids}), do: {:conflict, "unfinished"}
  defp error_status(:photo_required), do: {:unprocessable_entity, "photo_required"}
  defp error_status(:invalid_photo), do: {:unprocessable_entity, "invalid_photo"}
  defp error_status(:invalid_no_photo_reason), do: {:unprocessable_entity, "invalid_no_photo_reason"}
  defp error_status(:no_photo_details_required), do: {:unprocessable_entity, "no_photo_details_required"}
  defp error_status(:not_picked), do: {:conflict, "not_picked"}
  defp error_status(_), do: {:unprocessable_entity, "invalid"}

  defp maybe_put(map, _key, value) when value in [nil, false], do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp get(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(Order, uuid)
      :error -> nil
    end
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> json(%{error: "not_found"})

  defp require_provider(conn, _opts) do
    if Udo.Messages.provider?(conn.assigns.current_user) do
      conn
    else
      conn |> put_status(:forbidden) |> json(%{error: "providers_only"}) |> halt()
    end
  end
end
