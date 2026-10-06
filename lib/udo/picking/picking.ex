defmodule Udo.Picking do
  @moduledoc """
  The one write path for an order's status, items and money after it is placed.

  Every write runs through `mutate/3`: lock the row, normalize the items, apply
  the change, bump item versions and the order `rev`, recompute totals, save
  with `Order.pick_changeset/2`, and broadcast on `"picking:<order_id>"` only
  after the transaction commits.

  Customer rules read the current state, never a sticky flag:

    * `can_cancel?/1`: no shopper yet, or a shopper who hasn't picked anything
    * `can_edit_item?/2`: a pending line, before any shopper holds the order
    * `shopper_state/1`: "assigned" | "finding" (released, waiting) | "none"
  """

  import Ecto.Query, warn: false

  alias Udo.Repo
  alias Udo.Orders.{Order, Status}
  alias Udo.Picking.{Items, Totals}

  @pubsub Udo.PubSub

  def topic(order_id), do: "picking:#{order_id}"

  def subscribe(order_id), do: Phoenix.PubSub.subscribe(@pubsub, topic(order_id))

  ## Rules

  @doc "Any item the shopper has put in the cart (bought state). Customer decisions don't count."
  def picked_any?(%Order{items_snapshot: items}),
    do: Enum.any?(items || [], &(Items.stringify(&1)["pick_status"] in ["found", "short"]))

  def can_cancel?(%Order{status: status} = order) do
    Status.claimable?(status) or (Status.pickable?(status) and not picked_any?(order))
  end

  @doc "Where the customer goes when they can't cancel: nil when they can."
  def cancel_route(%Order{} = order) do
    cond do
      Status.cancelled?(order.status) -> nil
      can_cancel?(order) -> nil
      order.shopper_id -> "message_shopper"
      true -> "support"
    end
  end

  def can_edit_item?(%Order{} = order, item) do
    Status.claimable?(order.status) and is_nil(order.shopper_id) and
      (Items.stringify(item)["pick_status"] || "pending") == "pending"
  end

  def shopper_state(%Order{} = order) do
    cond do
      order.shopper_id -> "assigned"
      Status.claimable?(order.status) and order.released_at -> "finding"
      true -> "none"
    end
  end

  ## Customer actions

  @doc """
  Customer edits a line before any shopper holds the order.
  `action` is `:remove`, `:inc` or `:dec`.
  """
  def customer_edit(order_id, user, line_id, action) when action in [:remove, :inc, :dec] do
    mutate(order_id, :items_edited, fn order ->
      item = Items.find(order.items_snapshot, line_id)

      cond do
        order.user_id != user.id -> {:error, :forbidden}
        is_nil(item) -> {:error, :line_not_found}
        not can_edit_item?(order, item) -> {:error, :not_editable}
        true -> {:ok, %{items_snapshot: edit_items(order.items_snapshot, line_id, action)}}
      end
    end)
  end

  defp edit_items(items, line_id, :remove), do: Enum.reject(items, &(&1["line_id"] == line_id))

  defp edit_items(items, line_id, action) do
    Enum.map(items, fn
      %{"line_id" => ^line_id} = item ->
        qty = if action == :inc, do: item["qty"] + 1, else: max(1, item["qty"] - 1)
        Map.put(item, "qty", qty)

      item ->
        item
    end)
  end

  @doc """
  Customer cancel. Allowed while `can_cancel?/1`; otherwise
  `{:error, {:cannot_cancel, cancel_route}}`.

  Payments: once capture exists, this must void the authorization.
  """
  def customer_cancel(order_id, user) do
    mutate(order_id, :cancelled, fn order ->
      cond do
        order.user_id != user.id -> {:error, :forbidden}
        Status.cancelled?(order.status) -> :noop
        can_cancel?(order) -> {:ok, cancel_attrs("customer", nil)}
        true -> {:error, {:cannot_cancel, cancel_route(order)}}
      end
    end)
  end

  @doc """
  Admin cancel, from any non-terminal status. The caller checks the admin role.

  Payments: once capture exists, this must void the authorization, or refund
  if already captured.
  """
  def admin_cancel(order_id, reason \\ nil) do
    mutate(order_id, :cancelled, fn order ->
      cond do
        Status.cancelled?(order.status) -> :noop
        Status.terminal?(order.status) -> {:error, :not_cancellable}
        true -> {:ok, cancel_attrs("admin", reason)}
      end
    end)
  end

  defp cancel_attrs(by, reason) do
    %{
      status: "cancelled",
      cancelled_at: now(),
      cancelled_by: by,
      cancel_reason: reason && String.slice(String.trim(reason), 0, 500),
      next_deadline_at: nil
    }
  end

  ## Worker actions (the caller checks the worker is a provider)

  # Pick fields a release or an undo clears.
  @pick_keys ~w(quantity_picked weight weight_flag reason worker_note picked_at)

  # A release resets what only the old shopper's cart holds; the customer's
  # decisions (replaced, removed, a pending replacement) stay.
  @released_statuses ~w(picking found short out_of_stock)

  @recent_ops 20

  @doc """
  Takes the order. Repeating it by the same worker is a no-op; another
  worker's claim is `{:error, :claimed_by_other}`.
  """
  def claim(order_id, worker) do
    mutate(order_id, :claimed, fn order ->
      cond do
        order.shopper_id == worker.id ->
          :noop

        order.shopper_id ->
          {:error, :claimed_by_other}

        not Status.claimable?(order.status) ->
          {:error, :not_claimable}

        true ->
          {:ok,
           %{
             shopper_id: worker.id,
             status: "picking",
             claimed_at: order.claimed_at || now(),
             # Captured once, at the first claim; never overwritten.
             checkout_totals: order.checkout_totals || Totals.snapshot(order),
             last_pick_activity_at: now()
           }}
      end
    end)
  end

  @doc "The shopper gives the order back while picking. After picked, only an admin can reassign."
  def unclaim(order_id, worker) do
    mutate(order_id, :released, fn order ->
      cond do
        is_nil(order.shopper_id) -> :noop
        order.shopper_id != worker.id -> {:error, :claimed_by_other}
        not Status.pickable?(order.status) -> {:error, :use_admin_reassign}
        true -> {:ok, release_changes(order, "worker_unclaimed")}
      end
    end)
  end

  defp release_changes(order, reason) do
    items =
      Enum.map(order.items_snapshot, fn item ->
        if item["pick_status"] in @released_statuses,
          do: item |> Map.drop(@pick_keys) |> Map.put("pick_status", "pending"),
          else: item
      end)

    %{
      items_snapshot: items,
      shopper_id: nil,
      status: "confirmed",
      released_at: now(),
      release_reason: reason
    }
  end

  @doc """
  The shopper records what happened to one line. `params` (string keys):

    * `"status"`: `found` | `short` | `out_of_stock` | `picking` | `pending` (undo)
    * `"quantity_picked"`, `"weight"` (by-weight lines), `"reason"`, `"note"`
    * `"base_version"`: the line's `version` the app last saw
    * `"client_op_id"`: unique per tap, so a retried request is applied once

  Errors that carry the current line, so the app can reconcile:
  `{:error, {:stale, item}}`, `{:error, {:decided, item}}`.
  """
  def update_item(order_id, worker, line_id, params) do
    op_id = params["client_op_id"]

    mutate(order_id, :item_updated, fn order ->
      item = Items.find(order.items_snapshot, line_id)

      cond do
        order.shopper_id != worker.id ->
          {:error, :not_your_order}

        not Status.pickable?(order.status) ->
          {:error, :not_picking}

        is_nil(item) ->
          {:error, :line_not_found}

        # A retry of a request that already landed: answer with the current state.
        op_id && op_id in (item["recent_op_ids"] || []) ->
          :noop

        params["status"] != "picking" and stale?(item, params["base_version"]) ->
          {:error, {:stale, item}}

        true ->
          with {:ok, updated} <- apply_pick(item, params) do
            {:ok,
             %{
               items_snapshot: put_line(order.items_snapshot, remember_op(updated, op_id), params["status"]),
               last_pick_activity_at: now()
             }}
          end
      end
    end)
  end

  defp put_line(items, %{"line_id" => line_id} = updated, status) do
    Enum.map(items, fn
      %{"line_id" => ^line_id} -> updated
      # Only one line is "being picked" at a time.
      %{"pick_status" => "picking"} = other when status == "picking" -> Map.put(other, "pick_status", "pending")
      other -> other
    end)
  end

  defp stale?(_item, nil), do: false
  defp stale?(item, base), do: Items.to_int(base) != (item["version"] || 0)

  defp apply_pick(item, %{"status" => "pending"}) do
    if item["decided_by"],
      do: {:error, {:decided, item}},
      else: {:ok, item |> Map.drop(@pick_keys) |> Map.put("pick_status", "pending")}
  end

  defp apply_pick(item, %{"status" => "picking"}) do
    if item["pick_status"] in ["pending", "picking"],
      do: {:ok, Map.put(item, "pick_status", "picking")},
      else: {:ok, item}
  end

  defp apply_pick(item, %{"status" => "out_of_stock"} = params) do
    {:ok,
     item
     |> Map.drop(@pick_keys)
     |> Map.merge(%{
       "pick_status" => "out_of_stock",
       "reason" => text(params["reason"], 200) || "Out of stock",
       "worker_note" => text(params["note"], 500),
       "picked_at" => DateTime.to_iso8601(now())
     })}
  end

  defp apply_pick(%{"sold_by_weight" => true} = item, %{"status" => s} = params)
       when s in ["found", "short"] do
    qty = item["qty"] || 1

    with {:ok, weight} <- parse_weight(params["weight"]),
         :ok <- within_hard_cap(weight, qty) do
      soft_cap = Decimal.max(Decimal.mult(Decimal.new("1.5"), qty), Decimal.new(qty + 1))

      {:ok,
       item
       |> Map.drop(@pick_keys)
       |> Map.merge(%{
         "pick_status" => "found",
         "quantity_picked" => qty,
         "weight" => Decimal.to_string(weight, :normal),
         "weight_flag" => Decimal.gt?(weight, soft_cap),
         "worker_note" => text(params["note"], 500),
         "picked_at" => DateTime.to_iso8601(now())
       })}
    end
  end

  defp apply_pick(item, %{"status" => s} = params) when s in ["found", "short"] do
    qty = item["qty"] || 1
    picked = if params["quantity_picked"] in [nil, ""], do: qty, else: Items.to_int(params["quantity_picked"])

    if picked < 1 or picked > qty do
      {:error, :invalid_quantity}
    else
      # The server decides found vs short.
      {:ok,
       item
       |> Map.drop(@pick_keys)
       |> Map.merge(%{
         "pick_status" => if(picked < qty, do: "short", else: "found"),
         "quantity_picked" => picked,
         "worker_note" => text(params["note"], 500),
         "picked_at" => DateTime.to_iso8601(now())
       })}
    end
  end

  defp apply_pick(_item, _params), do: {:error, :invalid_status}

  defp parse_weight(value) do
    case value && Decimal.parse(to_string(value)) do
      {w, ""} -> if Decimal.gt?(w, 0), do: {:ok, w |> Decimal.round(3) |> Decimal.normalize()}, else: {:error, :weight_required}
      _ -> {:error, :weight_required}
    end
  end

  # Over the soft cap is allowed (flagged for the customer); this only stops typos.
  defp within_hard_cap(weight, qty) do
    hard_cap = Decimal.add(Decimal.mult(qty, 3), 2)
    if Decimal.gt?(weight, hard_cap), do: {:error, :weight_out_of_range}, else: :ok
  end

  defp remember_op(item, nil), do: item

  defp remember_op(item, op_id),
    do: Map.put(item, "recent_op_ids", Enum.take([op_id | item["recent_op_ids"] || []], @recent_ops))

  defp text(nil, _max), do: nil

  defp text(value, max) do
    case value |> to_string() |> String.trim() |> String.slice(0, max) do
      "" -> nil
      text -> text
    end
  end

  @doc "Keeps a claim alive while the app is open. No rev bump, no broadcast."
  def touch(order_id, worker) do
    with {:ok, id} <- Ecto.UUID.cast(order_id) do
      Order
      |> where([o], o.id == ^id and o.shopper_id == ^worker.id and o.status == "picking")
      |> Repo.update_all(set: [last_pick_activity_at: now()])
    end

    :ok
  end

  ## Write path

  @doc """
  Locks the order and applies `fun`, which gets the order with normalized
  items and returns `{:ok, changes}`, `:noop` (nothing to write, e.g. a
  repeated request) or `{:error, reason}`.

  Returns `{:ok, order}` or `{:error, reason}`. The event `kind` is broadcast
  after commit, never for a no-op.
  """
  def mutate(order_id, kind, fun) do
    with {:ok, id} <- Ecto.UUID.cast(order_id) do
      Repo.transaction(fn ->
        order = lock(id) || Repo.rollback(:not_found)
        order = %{order | items_snapshot: Items.normalize_all(order.items_snapshot)}

        case fun.(order) do
          {:ok, changes} -> {:changed, save(order, changes)}
          :noop -> {:unchanged, order}
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, {:changed, order}} ->
          broadcast(order, kind)
          {:ok, order}

        {:ok, {:unchanged, order}} ->
          {:ok, order}

        {:error, reason} ->
          {:error, reason}
      end
    else
      :error -> {:error, :not_found}
    end
  end

  defp lock(id), do: Order |> where([o], o.id == ^id) |> lock("FOR UPDATE") |> Repo.one()

  defp save(order, changes) do
    now = now()
    old_items = order.items_snapshot
    new_items = Map.get(changes, :items_snapshot, old_items)
    order_after = struct(order, Map.take(changes, [:claimed_at, :status, :shopper_id]))

    {items, totals} =
      Totals.apply(order_after, Items.bump_versions(old_items, new_items, now))

    attrs =
      changes
      |> Map.merge(totals)
      |> Map.merge(%{items_snapshot: items, rev: (order.rev || 0) + 1})

    # The struct holds the normalized items, which can differ from what is stored
    # (new line_ids, string money); clear them so the cast always writes the list.
    order
    |> Map.put(:items_snapshot, nil)
    |> Order.pick_changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, saved} -> saved
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp broadcast(order, kind) do
    Phoenix.PubSub.broadcast(@pubsub, topic(order.id), {:picking_event, %{kind: kind, order: order}})
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
