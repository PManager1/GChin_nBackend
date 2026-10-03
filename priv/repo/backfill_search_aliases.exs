# One-off: copies searchAliases from the Mongo export (priv/repo/brands.json)
# into brands.search_aliases where it is still empty, so admin edits made
# after the migration are never overwritten. Safe to run more than once.
#
#   mix run priv/repo/backfill_search_aliases.exs

import Ecto.Query
alias Udo.Repo
alias Udo.Brands.Brand

json_path = Path.join([File.cwd!(), "priv/repo/brands.json"])

extract_id = fn
  %{"_id" => %{"$oid" => oid}} -> oid
  %{"_id" => id} when is_binary(id) -> id
  %{"id" => id} -> id
end

clean = fn aliases ->
  aliases
  |> Enum.filter(&is_binary/1)
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))
  |> Enum.uniq()
end

updated =
  json_path
  |> File.read!()
  |> String.split("\n", trim: true)
  |> Enum.map(&Jason.decode!/1)
  |> Enum.reduce(0, fn b, count ->
    case clean.(List.wrap(b["searchAliases"])) do
      [] ->
        count

      aliases ->
        {n, _} =
          from(x in Brand,
            where:
              x.id == ^extract_id.(b) and
                (is_nil(x.search_aliases) or fragment("cardinality(?) = 0", x.search_aliases))
          )
          |> Repo.update_all(set: [search_aliases: aliases])

        count + n
    end
  end)

IO.puts("Backfilled search_aliases on #{updated} brands.")
