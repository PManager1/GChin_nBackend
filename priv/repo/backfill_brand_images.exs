# One-off: copies carouselImages / imageTags / tags from the Mongo export
# (priv/repo/brands.json) into brands rows where those columns are still empty.
# seeds.exs inserts with on_conflict: :nothing, so it can't fill existing rows.
#
#   mix run priv/repo/backfill_brand_images.exs

import Ecto.Query
alias Udo.Repo
alias Udo.Brands.Brand

json_path = Path.join([File.cwd!(), "priv/repo/brands.json"])

extract_id = fn
  %{"_id" => %{"$oid" => oid}} -> oid
  %{"_id" => id} when is_binary(id) -> id
  %{"id" => id} -> id
end

{carousel, tagged, brand_tagged} =
  json_path
  |> File.read!()
  |> String.split("\n", trim: true)
  |> Enum.map(&Jason.decode!/1)
  |> Enum.reduce({0, 0, 0}, fn b, {carousel, tagged, brand_tagged} ->
    id = extract_id.(b)

    {c, _} =
      case b["carouselImages"] do
        [_ | _] = images ->
          from(x in Brand,
            where:
              x.id == ^id and
                (is_nil(x.carousel_images) or fragment("cardinality(?) = 0", x.carousel_images))
          )
          |> Repo.update_all(set: [carousel_images: images])

        _ ->
          {0, nil}
      end

    {t, _} =
      case b["imageTags"] do
        tags when is_map(tags) and map_size(tags) > 0 ->
          from(x in Brand, where: x.id == ^id and (is_nil(x.image_tags) or x.image_tags == ^%{}))
          |> Repo.update_all(set: [image_tags: tags])

        _ ->
          {0, nil}
      end

    {bt, _} =
      case b["tags"] do
        [_ | _] = tags ->
          from(x in Brand,
            where: x.id == ^id and (is_nil(x.tags) or fragment("cardinality(?) = 0", x.tags))
          )
          |> Repo.update_all(set: [tags: tags])

        _ ->
          {0, nil}
      end

    {carousel + c, tagged + t, brand_tagged + bt}
  end)

IO.puts(
  "Backfilled carousel_images on #{carousel} brands, image_tags on #{tagged}, tags on #{brand_tagged}."
)
