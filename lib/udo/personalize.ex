defmodule Udo.Personalize do
  @moduledoc """
  Admin UI preferences (sort buttons, active filters, tabs, ...).

  Stored in the `metadata` table as a single row with type = "personalize".
  The prefs live in the `data` jsonb column, keyed by page:

      %{"adminBrands" => %{"sortBy" => "newest", "activeTypes" => ["food"]},
        "brandDetailPrefs" => %{"<brand_id>" => %{"activeTab" => "menu"}}, ...}

  Used by the SUS-this admin pages via GET/PUT /api/v1/admin/personalize.
  No auth: there is one admin user.
  """
  import Ecto.Query, warn: false

  alias Udo.{Metadata, Repo}

  @type_name "personalize"

  @doc "The stored prefs map, or %{} if nothing has been saved yet."
  def get do
    case current_row() do
      nil -> %{}
      row -> prefs(row)
    end
  end

  @doc "Deep-merges params into the stored prefs, creating the row if needed."
  def update(params) when is_map(params) do
    case current_row() do
      nil ->
        %Metadata{}
        |> Metadata.changeset(%{id: Metadata.new_id(), type: @type_name, data: params})
        |> Repo.insert()

      row ->
        row
        |> Metadata.changeset(%{data: deep_merge(prefs(row), params)})
        |> Repo.update()
    end
  end

  @recent_brands_max 5

  @doc "Brand ids opened most recently (newest first), shared by all admins."
  def recent_brand_ids do
    case get()["recentBrands"] do
      ids when is_list(ids) -> Enum.filter(ids, &is_binary/1)
      _ -> []
    end
  end

  @doc "Moves `brand_id` to the front of the recent brands list (max #{@recent_brands_max})."
  def record_recent_brand(brand_id) when is_binary(brand_id) do
    ids = [brand_id | List.delete(recent_brand_ids(), brand_id)] |> Enum.take(@recent_brands_max)
    update(%{"recentBrands" => ids})
  end

  # ── Private ──

  # Migrated data may hold more than one personalize row; use the latest.
  defp current_row do
    from(m in Metadata,
      where: m.type == @type_name,
      order_by: [desc: m.updated_at],
      limit: 1
    )
    |> Repo.one()
  end

  # Rows migrated from Mongo hold the prefs one level down, under "data".
  # Saving writes them back flat, so this unwrap only matters until then.
  defp prefs(%{data: %{"data" => inner} = data}) when map_size(data) == 1 and is_map(inner),
    do: inner

  defp prefs(%{data: data}), do: data || %{}

  # Maps merge recursively so saving one brand's tab keeps the others.
  # Anything else (lists, strings, nil) replaces the old value.
  defp deep_merge(left, right) when is_map(left) and is_map(right) do
    Map.merge(left, right, fn _key, l, r -> deep_merge(l, r) end)
  end

  defp deep_merge(_left, right), do: right
end
