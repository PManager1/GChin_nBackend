defmodule UdoWeb.Admin.AdminCallJSON do
  @moduledoc "Udo.Call as camelCase JSON for /api/v1/a/calls. Times are UTC ISO8601."

  def call(c) do
    %{
      id: c.id,
      restaurantName: c.restaurant_name,
      contactName: c.contact_name,
      phone: c.phone,
      city: c.city,
      state: c.state,
      zip: c.zip,
      status: c.status,
      priority: c.priority,
      tags: c.tags,
      followUpAt: c.follow_up_at,
      lastCalledAt: c.last_called_at,
      callCount: c.call_count,
      comments: Enum.map(c.comments, &comment/1),
      brandId: c.brand_id,
      leadId: c.lead_id,
      deletedAt: c.deleted_at,
      insertedAt: c.inserted_at,
      updatedAt: c.updated_at
    }
  end

  defp comment(m), do: %{at: m["at"], by: m["by"], byName: m["by_name"], text: m["text"]}

  def warnings([]), do: []
  def warnings(matches), do: [%{type: "duplicate_phone", matches: matches}]

  def error_message({msg, opts}) do
    Enum.reduce(opts, msg, fn {k, v}, acc -> String.replace(acc, "%{#{k}}", to_string(v)) end)
  end

  @doc "follow_up_at => followUpAt, for changeset error keys."
  def camel_keys(map) do
    Map.new(map, fn {k, v} ->
      [first | rest] = k |> to_string() |> String.split("_")
      {first <> Enum.map_join(rest, &String.capitalize/1), v}
    end)
  end
end
