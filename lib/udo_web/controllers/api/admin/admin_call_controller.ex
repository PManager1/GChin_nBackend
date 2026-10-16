defmodule UdoWeb.Admin.AdminCallController do
  use UdoWeb, :controller

  # /api/v1/a/calls: the restaurant call log (same rules as /a/calls, both use Udo.Calls).
  # Admins only (the :admin_api pipeline: 401 with no token, 403 for non-admins).
  # Bodies and replies use camelCase keys (restaurantName, followUpAt, ...). Times are UTC ISO8601.

  alias Udo.Calls
  alias UdoWeb.Admin.AdminCallJSON

  # camelCase body key => Udo.Call field
  @fields %{
    "restaurantName" => "restaurant_name",
    "contactName" => "contact_name",
    "phone" => "phone",
    "city" => "city",
    "state" => "state",
    "zip" => "zip",
    "status" => "status",
    "priority" => "priority",
    "tags" => "tags",
    "followUpAt" => "follow_up_at",
    "brandId" => "brand_id",
    "leadId" => "lead_id",
    "comment" => "comment"
  }

  @doc """
  GET /api/v1/a/calls?status=&priority=&tag=&city=&q=&deleted=1&sort=&dir=&page=&perPage=
  Every status is listed; deleted rows are left out unless deleted=1.
  """
  def index(conn, params) do
    page = int(params["page"], 1)
    per_page = int(params["perPage"], Calls.per_page())
    sort = params["sort"] |> then(&if(&1 in Calls.sorts(), do: &1, else: Calls.default_sort()))

    dir =
      if params["dir"] in ~w(asc desc),
        do: String.to_existing_atom(params["dir"]),
        else: Calls.default_dir(sort)

    {rows, total} = Calls.list(params, {sort, dir}, page: page, per_page: per_page)

    json(conn, %{
      data: Enum.map(rows, &AdminCallJSON.call/1),
      total: total,
      page: page,
      perPage: min(max(per_page, 1), 200)
    })
  end

  @doc "GET /api/v1/a/calls/follow-ups: {overdue, today, upcoming}, each sorted by date."
  def follow_ups(conn, _params) do
    groups = Calls.due_follow_ups()

    json(conn, %{
      data: Map.new(groups, fn {k, rows} -> {k, Enum.map(rows, &AdminCallJSON.call/1)} end)
    })
  end

  def show(conn, %{"id" => id}) do
    case Calls.fetch(id) do
      {:ok, call} -> json(conn, %{data: AdminCallJSON.call(call)})
      e -> error(conn, e)
    end
  end

  @doc "POST /api/v1/a/calls. A phone already in calls or leads comes back in `warnings`; it still saves."
  def create(conn, params) do
    case Calls.create(attrs(params), conn.assigns.current_user) do
      {:ok, call} ->
        conn
        |> put_status(:created)
        |> json(%{
          data: AdminCallJSON.call(call),
          warnings: AdminCallJSON.warnings(Calls.phone_matches(call.phone, call.id))
        })

      e ->
        error(conn, e)
    end
  end

  def update(conn, %{"id" => id} = params) do
    with {:ok, call} <- Calls.fetch(id),
         {:ok, call} <- Calls.update(call, attrs(params)) do
      json(conn, %{data: AdminCallJSON.call(call)})
    else
      e -> error(conn, e)
    end
  end

  @doc "POST /api/v1/a/calls/:id/log: call count + 1, last called now, plus status/priority/tags/followUpAt/comment."
  def log(conn, %{"id" => id} = params) do
    with {:ok, call} <- Calls.fetch(id),
         {:ok, call} <- Calls.log_call(call, attrs(params), conn.assigns.current_user) do
      json(conn, %{data: AdminCallJSON.call(call)})
    else
      e -> error(conn, e)
    end
  end

  @doc ~S|POST /api/v1/a/calls/:id/comments  body: {"text": "..."}|
  def add_comment(conn, %{"id" => id} = params) do
    with {:ok, call} <- Calls.fetch(id),
         {:ok, call} <- Calls.add_comment(call, params["text"], conn.assigns.current_user) do
      json(conn, %{data: AdminCallJSON.call(call)})
    else
      e -> error(conn, e)
    end
  end

  @doc "DELETE /api/v1/a/calls/:id: soft delete (POST .../restore brings it back)."
  def delete(conn, %{"id" => id}) do
    with {:ok, call} <- Calls.fetch(id),
         {:ok, call} <- Calls.soft_delete(call) do
      json(conn, %{data: AdminCallJSON.call(call)})
    else
      e -> error(conn, e)
    end
  end

  def restore(conn, %{"id" => id}) do
    with {:ok, call} <- Calls.fetch(id),
         {:ok, call} <- Calls.restore(call) do
      json(conn, %{data: AdminCallJSON.call(call)})
    else
      e -> error(conn, e)
    end
  end

  defp attrs(params),
    do: for({k, f} <- @fields, Map.has_key?(params, k), into: %{}, do: {f, params[k]})

  defp int(value, default) do
    case Integer.parse(to_string(value)) do
      {n, ""} -> n
      _ -> default
    end
  end

  defp error(conn, {:error, :not_found}), do: send_error(conn, :not_found, "Call not found")

  defp error(conn, {:error, :blank}),
    do: send_error(conn, :unprocessable_entity, "Comment text is required")

  defp error(conn, {:error, %Ecto.Changeset{} = cs}) do
    errors = Ecto.Changeset.traverse_errors(cs, &AdminCallJSON.error_message/1)

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{error: "Invalid call", errors: AdminCallJSON.camel_keys(errors)})
  end

  defp send_error(conn, status, msg), do: conn |> put_status(status) |> json(%{error: msg})
end
