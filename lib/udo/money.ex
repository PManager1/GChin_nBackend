defmodule Udo.Money do
  @moduledoc """
  Exact money for orders. Amounts are `Decimal`s in code and two-decimal
  strings ("3.49") inside jsonb maps, never floats.
  """

  import Kernel, except: [round: 1, to_string: 1]

  @doc """
  Any stored or submitted amount as a Decimal rounded to cents (half-up).

  Floats go through their two-decimal text form (3.49 → "3.49"), never
  `Decimal.from_float/1`, which keeps the binary tail.
  """
  @spec new(term()) :: Decimal.t()
  def new(%Decimal{} = d), do: round(d)
  def new(n) when is_integer(n), do: Decimal.new(n) |> round()
  def new(f) when is_float(f), do: f |> :erlang.float_to_binary(decimals: 2) |> Decimal.new()

  def new(s) when is_binary(s) do
    case Decimal.parse(String.trim(s)) do
      {d, ""} -> round(d)
      _ -> zero()
    end
  end

  def new(_), do: zero()

  @doc "Two-decimal string for jsonb maps and JSON."
  @spec to_string(term()) :: String.t()
  def to_string(amount), do: amount |> new() |> Decimal.to_string(:normal)

  def round(%Decimal{} = d), do: Decimal.round(d, 2, :half_up)

  def zero, do: Decimal.new("0.00")

  def add(a, b), do: Decimal.add(new(a), new(b)) |> round()

  def sum(amounts), do: Enum.reduce(amounts, zero(), &add/2)

  @doc "Price × quantity (or weight), rounded to cents."
  def mult(price, qty), do: Decimal.mult(new(price), decimal(qty)) |> round()

  # Quantities and weights are not money: keep their precision until the product is rounded.
  defp decimal(%Decimal{} = d), do: d
  defp decimal(n) when is_integer(n), do: Decimal.new(n)
  defp decimal(f) when is_float(f), do: f |> :erlang.float_to_binary(decimals: 3) |> Decimal.new()

  defp decimal(s) when is_binary(s) do
    case Decimal.parse(String.trim(s)) do
      {d, ""} -> d
      _ -> Decimal.new(0)
    end
  end

  defp decimal(_), do: Decimal.new(0)
end
