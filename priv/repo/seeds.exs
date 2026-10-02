alias Udo.Repo
alias Udo.Brands.Brand

json_path = Path.join([File.cwd!(), "priv/repo/brands.json"])

defmodule MongoParser do
  def extract_id(%{"_id" => %{"$oid" => oid}}), do: oid
  def extract_id(%{"id" => id}), do: id
  def extract_id(%{"_id" => id}) when is_binary(id), do: id

  def parse_date(%{"$date" => iso_str}) when is_binary(iso_str) do
    case DateTime.from_iso8601(iso_str) do
      {:ok, dt, _} -> dt |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)
      _ -> NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    end
  end
  def parse_date(_), do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

  def ensure_list(val) when is_list(val), do: val
  def ensure_list(_), do: []
end

case File.read(json_path) do
  {:ok, binary} ->
    brands_raw =
      binary
      |> String.split("\n", trim: true)
      |> Enum.map(&Jason.decode!/1)

    results =
      Enum.map(brands_raw, fn b ->
        created = MongoParser.parse_date(b["createdAt"])
        updated = MongoParser.parse_date(b["updatedAt"])

        attrs = %{
          id: MongoParser.extract_id(b),
          name: b["name"] || "Unknown Brand",
          brand_type: b["brandType"] || b["brand_type"] || "grocery",
          logo_url: b["logoUrl"] || b["logo_url"],
          banner_url: b["bannerUrl"] || b["banner_url"],
          is_active: Map.get(b, "isActive", true),
          countries: MongoParser.ensure_list(b["countries"]),
          tags: MongoParser.ensure_list(b["tags"]),
          carousel_images: MongoParser.ensure_list(b["carouselImages"]),
          image_tags: b["imageTags"] || %{},
          accept_online_orders: Map.get(b, "acceptOnlineOrders", true),
          bot_ordering: Map.get(b, "botOrdering", false),
          manual_location_count: Map.get(b, "manualLocationCount", 0),
          automation_status: b["automationStatus"],
          automation_notes: b["automationNotes"],
          inserted_at: created,
          updated_at: updated
        }

        %Brand{}
        |> Brand.changeset(attrs)
        |> Repo.insert(on_conflict: :nothing, conflict_target: :id)
      end)

    successful = Enum.count(results, &match?({:ok, _}, &1))
    errors = Enum.filter(results, &match?({:error, _}, &1))

    IO.puts("Successfully migrated #{successful} Mongo brands into Supabase!")

    if length(errors) > 0 do
      IO.puts("\nEncountered #{length(errors)} errors:")
      Enum.each(errors, fn {:error, cs} -> IO.inspect(cs.errors) end)
    end

  {:error, reason} ->
    IO.puts("ERROR: Could not read #{json_path}. Reason: #{inspect(reason)}")
end
