defmodule Udo.CartUrl do
  @moduledoc """
  Cart URL encode/decode helpers.

  Replaces `cartUrl.ts` from the SU app. Encodes cart items into URL query
  strings for deep-linking to checkout, and decodes them back.
  """

  @doc """
  Builds a URL query string from cart items and store info.

  ## Examples

      iex> Udo.CartUrl.build_cart_query([...], "store1", "Walmart", "https://...")
      "items=...&storeId=store1&storeName=Walmart&storeLogo=..."
  """
  @spec build_cart_query([map()], String.t(), String.t(), String.t()) :: String.t()
  def build_cart_query(items, store_id, store_name, store_logo) do
    encoded_items =
      items
      |> Enum.map(fn item ->
        %{
          productId: item.product_id || "",
          name: item.name || "",
          price: item.price || 0,
          quantity: item.quantity || 1,
          image: item.image || "",
          note: item.note || "",
          replacements: item.replacements || []
        }
        |> URI.encode_query()
      end)
      |> Enum.join(",")

    URI.encode_query(%{
      "items" => encoded_items,
      "storeId" => store_id,
      "storeName" => store_name,
      "storeLogo" => store_logo
    })
  end

  @doc """
  Decodes cart items from a URL query string.

  Returns a map with `:items`, `:store_id`, `:store_name`, and `:store_logo`.
  """
  @spec decode_cart_items(String.t()) :: %{
          items: [map()],
          store_id: String.t(),
          store_name: String.t(),
          store_logo: String.t()
        }
  def decode_cart_items(query_string) do
    params = URI.decode_query(query_string)

    items =
      case Map.get(params, "items", "") do
        "" ->
          []

        encoded ->
          encoded
          |> String.split(",")
          |> Enum.map(&URI.decode_query/1)
      end

    %{
      items: items,
      store_id: Map.get(params, "storeId", ""),
      store_name: Map.get(params, "storeName", ""),
      store_logo: Map.get(params, "storeLogo", "")
    }
  end

  @doc """
  Decodes cart IDs from a URL query string (legacy format).
  """
  @spec decode_cart_ids(String.t()) :: [String.t()]
  def decode_cart_ids(query_string) do
    params = URI.decode_query(query_string)
    ids = Map.get(params, "items", "")
    if ids == "", do: [], else: String.split(ids, ",")
  end
end
