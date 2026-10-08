defmodule Udo.Orders.OrderNumberTest do
  use ExUnit.Case, async: true

  alias Udo.Orders.Order

  defp number(brand_name) do
    %Order{}
    |> Order.changeset(%{brand_name: brand_name})
    |> Ecto.Changeset.get_field(:order_number)
  end

  test "prefixes the order number with the store name" do
    assert number("ALDI") =~ ~r/\AALDI-[0-9A-F]{6}\z/
    assert number("Trader Joe's") =~ ~r/\ATRADERJOES-[0-9A-F]{6}\z/
    assert number("Whole Foods Market") =~ ~r/\AWHOLEFOODS-[0-9A-F]{6}\z/
  end

  test "falls back to UDO when the store name has no usable characters" do
    assert number("") =~ ~r/\AUDO-[0-9A-F]{6}\z/
    assert number(nil) =~ ~r/\AUDO-[0-9A-F]{6}\z/
    assert number("¡¿!") =~ ~r/\AUDO-[0-9A-F]{6}\z/
  end
end
