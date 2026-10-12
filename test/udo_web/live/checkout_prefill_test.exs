defmodule UdoWeb.CheckoutPrefillTest do
  use UdoWeb.ConnCase, async: true

  import Mox
  import Phoenix.LiveViewTest
  import Udo.ZoneFixtures, only: [dc_polygon!: 0, stub_google: 0, legacy_address!: 2]

  alias Udo.Repo

  setup :verify_on_exit!

  # Carts are priced from the store's catalog: store "brand-1" sells Milk (1 gal) at $3.49.
  defp milk_id do
    store = Udo.CatalogFixtures.store!(%{id: "brand-1", name: "Store"})
    Udo.CatalogFixtures.product!(store, "Milk", "3.49", description: "1 gal").product.id
  end

  setup do
    dc_polygon!()
    stub_google()
    :ok
  end

  # Signs in a user with these email/phone values and starts payment; returns the rendered page.
  defp payment_html(conn, fields) do
    user = Udo.ChatFixtures.user!() |> Ecto.Changeset.change(fields) |> Repo.update!()
    legacy_address!(user, "1600 Pennsylvania Ave NW, Washington, DC 20500")

    {:ok, _} =
      Udo.Carts.add_item(user.id, "brand-1", %{brand_name: "Store", product_id: milk_id(), name: "Milk", description: "1 gal", price: "3.49"})

    stub(Udo.PaymentsMock, :create_intent, fn cents, _meta, _opts ->
      {:ok, %{id: "pi_web", status: "requires_payment_method", amount: cents, amount_received: 0,
              client_secret: "pi_web_secret", created: 0, metadata: %{}}}
    end)

    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, view, _html} = conn |> init_test_session(%{"user_token" => token}) |> live(~p"/checkout?brand_id=brand-1")
    # The page shows Stripe's tax first (Pay waits for it); the hold checks that number.
    render_async(view)
    render_click(view, "start_payment")
  end

  test "prefills the account's email and phone", %{conn: conn} do
    html = payment_html(conn, email: "casey@example.com", phone: "+12025551234")
    assert html =~ ~s(data-email="casey@example.com")
    assert html =~ ~s(data-phone="+12025551234")
  end

  test "phone-only account: no email is sent", %{conn: conn} do
    html = payment_html(conn, email: nil, phone: "+12025551234")
    refute html =~ "data-email"
    assert html =~ ~s(data-phone="+12025551234")
  end

  test "a US number stored without a country code gets +1", %{conn: conn} do
    assert payment_html(conn, phone: "202-555-1234") =~ ~s(data-phone="+12025551234")
  end

  test "an unusable phone is left out instead of guessed", %{conn: conn} do
    refute payment_html(conn, phone: "12345") =~ "data-phone"
  end

  test "signed out: checkout still renders", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/checkout")
    refute html =~ "data-email"
    refute html =~ "data-phone"
  end
end
