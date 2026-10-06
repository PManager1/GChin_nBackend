defmodule Udo.Picking.Items do
  @moduledoc """
  The item maps inside `orders.items_snapshot`: string keys only, a stable
  `line_id`, exact money as strings, and a per-item `version`.

  Old clients still read `price` (a number) and `qty` (an integer); those keys
  keep their shape. New fields sit next to them.
  """

  alias Udo.Money

  @pick_statuses ~w(pending picking found short out_of_stock replacement_pending replaced removed)

  # Bookkeeping keys that don't count as a content change when bumping `version`.
  @meta_keys ~w(version updated_at line_total)

  def pick_statuses, do: @pick_statuses

  @doc """
  A new snapshot line from checkout data (atom or string keys).
  `product_info` carries catalog facts for the product, when known.
  """
  def new_line(attrs, product_info \\ %{}) do
    attrs = stringify(attrs)
    price = Money.new(attrs["unit_price"] || attrs["price"])

    attrs
    |> Map.merge(%{
      "line_id" => Ecto.UUID.generate(),
      "product_id" => blank_to_nil(attrs["product_id"]),
      "price" => Decimal.to_float(price),
      "unit_price" => Money.to_string(price),
      "qty" => to_int(attrs["qty"] || attrs["quantity"]),
      "sold_by_weight" => Map.get(product_info, :sold_by_weight, false) == true,
      "unit" => Map.get(product_info, :unit),
      "pick_status" => "pending",
      "version" => 0
    })
    |> Map.delete("quantity")
    |> then(&Map.put(&1, "line_total", Money.to_string(Money.mult(price, &1["qty"]))))
  end

  @doc "Normalizes stored items (old orders included) without changing what they mean."
  def normalize_all(items) when is_list(items), do: Enum.map(items, &normalize/1)
  def normalize_all(_), do: []

  def normalize(item) when is_map(item) do
    item = stringify(item)

    item
    |> Map.put_new_lazy("line_id", &Ecto.UUID.generate/0)
    |> Map.put("unit_price", Money.to_string(item["unit_price"] || item["price"]))
    |> Map.put("qty", to_int(item["qty"] || item["quantity"]))
    |> Map.put_new("pick_status", "pending")
    |> Map.put_new("sold_by_weight", false)
    |> Map.put_new("version", 0)
  end

  def normalize(_), do: normalize(%{})

  def find(items, line_id), do: Enum.find(items, &(&1["line_id"] == line_id))

  @doc "Same line, ignoring bookkeeping keys."
  def same_content?(a, b), do: Map.drop(a, @meta_keys) == Map.drop(b, @meta_keys)

  @doc "Bumps `version` and `updated_at` on every line whose content changed."
  def bump_versions(old_items, new_items, now) do
    old_by_id = Map.new(old_items, &{&1["line_id"], &1})

    Enum.map(new_items, fn item ->
      case old_by_id[item["line_id"]] do
        nil ->
          item

        old ->
          if same_content?(old, item),
            do: item,
            else: Map.merge(item, %{"version" => (old["version"] || 0) + 1, "updated_at" => DateTime.to_iso8601(now)})
      end
    end)
  end

  def stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  def to_int(n) when is_integer(n), do: n
  def to_int(n) when is_float(n), do: round(n)

  def to_int(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, _} -> i
      :error -> 1
    end
  end

  def to_int(_), do: 1

  defp blank_to_nil(v) when v in [nil, ""], do: nil
  defp blank_to_nil(v), do: to_string(v)
end
