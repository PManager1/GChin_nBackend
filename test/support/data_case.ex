defmodule Udo.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use Udo.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias Udo.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Udo.DataCase
    end
  end

  setup tags do
    Udo.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    # Payments behave like an always-working card unless a test sets expectations.
    Mox.stub_with(Udo.PaymentsMock, Udo.Payments.LogAdapter)
    # Stripe Tax answers like a place taxed at 8% of the items (fake_stripe_tax/2).
    Mox.stub(Udo.PaymentsMock, :calculate_tax, &fake_stripe_tax/2)

    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Udo.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  @doc """
  The default fake Stripe Tax answer in tests (a test's own `expect` wins). TEST ONLY: it
  answers the way Stripe would for a place where items are taxed at 8% (one rounded sum, fees
  untaxed), so totals in older tests read as before. The app itself never uses a rate: tax
  always comes from Stripe (`Udo.Payments.calculate_tax/3`).
  """
  def fake_stripe_tax(request, _opts) do
    items = for %{ref: "item-" <> _, amount_cents: cents} <- request.lines, do: cents
    tax = items |> Enum.sum() |> Decimal.new() |> Decimal.mult("0.08") |> Decimal.round(0) |> Decimal.to_integer()

    {:ok, %{id: "taxcalc_test_#{System.unique_integer([:positive])}", tax_cents: tax, shipping_tax_cents: 0,
            expires_at: 1_900_000_000, breakdown: []}}
  end

  @doc """
  The checkout as a current app build (or the web page) sends it to the hold: with the tax it
  showed and that quote's signed answer (`Udo.Payments.Checkout.quote/3`), so the tax gate lets
  it through. The hold then reuses the quote's calculation (no second Stripe call).
  """
  def shown_tax(user, attrs, opts \\ []) do
    {:ok, q} = Udo.Payments.Checkout.quote(user, attrs, opts)
    Map.merge(attrs, %{"shown_tax_cents" => q.tax_result.tax_cents, "tax_quote" => q.tax_quote})
  end

  @doc "What a card hold made with `fake_stripe_tax/2` carries (`tax_cents` for the cart)."
  def held_tax_meta(tax_cents),
    do: %{"tax_source" => "stripe", "tax_cents" => to_string(tax_cents), "tax_calc" => "taxcalc_test_held", "tax_ship" => "0"}

  @doc """
  A saved Stripe calculation for fixture orders: Stripe's tax of $8.00 on a $100.00 subtotal
  (the estimate while picking uses that rate), taxed at the White House. TEST ONLY.
  """
  def stripe_tax_details(extra \\ %{}) do
    Map.merge(
      %{"source" => "stripe", "calculation_id" => "taxcalc_fixture", "tax_cents" => 800, "subtotal_cents" => 10_000,
        "line_taxes" => [],
        "address" => %{"line1" => "1600 Pennsylvania Ave NW", "city" => "Washington", "state" => "DC",
                       "postal_code" => "20500", "country" => "US"}},
      extra
    )
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
