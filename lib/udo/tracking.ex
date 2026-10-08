defmodule Udo.Tracking do
  @moduledoc """
  The shopper's live location while an order is out for delivery
  (`Udo.Orders.Status.out_for_delivery?/1`: picked, in_transit).

  The worker's app pushes `"location"` on `"order:<id>"` (`UdoWeb.OrderChannel`).
  Every accepted point goes straight to the customer on `"tracking:<order_id>"`;
  one point every 20s is saved to `order_tracking_geologs` for the map on
  `/orders/:id`. Times are the server's; the phone's clock is kept for reference.

  Messages on the topic:

    * `{:worker_location, point}`: `%{lat, lng, accuracy, heading, speed, at}`
    * `{:tracking_ended, reason}`: `"completed" | "cancelled" | "released"`,
      sent by `Udo.Picking` where the status changes, so it doesn't depend on
      the worker's app being connected
  """

  import Ecto.Query, warn: false

  alias Udo.Repo
  alias Udo.Orders.{Order, Status}
  alias Udo.Tracking.Geolog

  @pubsub Udo.PubSub
  @log_interval_s 20
  @min_live_interval_ms 2_000
  @max_accuracy_m 50

  def log_interval_s, do: @log_interval_s
  def min_live_interval_ms, do: @min_live_interval_ms

  def topic(order_id), do: "tracking:#{order_id}"

  def subscribe(order_id), do: Phoenix.PubSub.subscribe(@pubsub, topic(order_id))

  def tracked?(status), do: Status.out_for_delivery?(status)

  @doc """
  Checks a `"location"` payload (string keys): `lat`, `lng`, `accuracy` (metres,
  iOS `horizontalAccuracy`) required; `heading`, `speed`, `client_at` (ISO 8601)
  optional. `{:error, reason}` for bad or untrustworthy fixes.
  """
  def validate_point(params, now \\ DateTime.utc_now())

  def validate_point(%{} = params, now) do
    lat = number(params["lat"])
    lng = number(params["lng"])
    accuracy = number(params["accuracy"])

    cond do
      is_nil(lat) or is_nil(lng) -> {:error, "invalid"}
      lat < -90 or lat > 90 or lng < -180 or lng > 180 -> {:error, "invalid"}
      lat == 0 and lng == 0 -> {:error, "invalid"}
      is_nil(accuracy) or accuracy <= 0 or accuracy > @max_accuracy_m -> {:error, "accuracy"}
      true ->
        {:ok,
         %{
           lat: lat,
           lng: lng,
           accuracy: accuracy,
           heading: non_negative(params["heading"]),
           speed: non_negative(params["speed"]),
           client_at: client_time(params["client_at"]),
           at: now
         }}
    end
  end

  def validate_point(_params, _now), do: {:error, "invalid"}

  @doc "Sends a point to everyone watching the order."
  def broadcast(order_id, point) do
    Phoenix.PubSub.broadcast(@pubsub, topic(order_id), {:worker_location, public(point)})
  end

  @doc "Tells everyone watching that live tracking stopped."
  def broadcast_ended(order_id, reason) do
    Phoenix.PubSub.broadcast(@pubsub, topic(order_id), {:tracking_ended, reason})
  end

  @doc """
  Saves `point` if at least #{@log_interval_s}s passed since `last_logged_at`,
  after re-reading the order: it must still be out for delivery and held by
  `worker_id`. `{:logged, at} | :skipped | {:ended, status}`.
  """
  def maybe_log(order_id, worker_id, point, last_logged_at) do
    if last_logged_at && DateTime.diff(point.at, last_logged_at, :millisecond) < @log_interval_s * 1000 do
      :skipped
    else
      case Repo.one(from o in Order, where: o.id == ^order_id, select: {o.status, o.shopper_id}) do
        {status, ^worker_id} ->
          if tracked?(status), do: insert(order_id, worker_id, point), else: {:ended, status}

        {status, _other} ->
          {:ended, status}

        nil ->
          {:ended, nil}
      end
    end
  end

  defp insert(order_id, worker_id, point) do
    %Geolog{}
    |> Geolog.changeset(%{
      order_id: order_id,
      worker_id: worker_id,
      latitude: point.lat,
      longitude: point.lng,
      accuracy_m: point.accuracy,
      heading: point.heading,
      speed: point.speed,
      recorded_at: point.at,
      client_recorded_at: point.client_at
    })
    |> Repo.insert!()

    {:logged, point.at}
  end

  @doc "When the order's newest point was saved, or nil."
  def last_logged_at(order_id) do
    Repo.one(from g in Geolog, where: g.order_id == ^order_id, select: max(g.recorded_at))
  end

  @doc "The newest saved point from `shopper_id` (not an earlier shopper), or nil."
  def last_point(_order_id, nil), do: nil

  def last_point(order_id, shopper_id) do
    Geolog
    |> where([g], g.order_id == ^order_id and g.worker_id == ^shopper_id)
    |> order_by([g], desc: g.recorded_at)
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> nil
      g -> to_point(g)
    end
  end

  @doc "Every saved point for the order, oldest first: `[%{lat, lng, at}]`."
  def list_path(order_id) do
    Geolog
    |> where([g], g.order_id == ^order_id)
    |> order_by([g], asc: g.recorded_at)
    |> select([g], %{lat: g.latitude, lng: g.longitude, at: g.recorded_at})
    |> Repo.all()
  end

  @doc "Deletes points older than `days` (config `:geolog_retention_days`, default 90)."
  def prune(days \\ retention_days(), now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -days * 86_400, :second)
    {count, _} = Repo.delete_all(from g in Geolog, where: g.recorded_at < ^cutoff)
    count
  end

  def retention_days, do: Application.get_env(:udo, :geolog_retention_days, 90)

  defp to_point(%Geolog{} = g) do
    %{lat: g.latitude, lng: g.longitude, accuracy: g.accuracy_m, heading: g.heading, speed: g.speed, at: g.recorded_at}
  end

  defp public(point), do: Map.take(point, [:lat, :lng, :accuracy, :heading, :speed, :at])

  defp number(n) when is_integer(n), do: n * 1.0
  defp number(n) when is_float(n), do: n
  defp number(_), do: nil

  # iOS reports -1 for an unknown course or speed.
  defp non_negative(n) do
    case number(n) do
      n when is_float(n) and n >= 0 -> n
      _ -> nil
    end
  end

  defp client_time(s) when is_binary(s) do
    case DateTime.from_iso8601(s) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp client_time(_), do: nil
end
