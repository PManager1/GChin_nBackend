defmodule UdoWeb.AdminOrdersLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.Orders.Order
  alias Udo.Picking.Items
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    customer = user!()

    # No payment_intent_id, so status changes never reach Stripe.
    order =
      %Order{}
      |> Order.changeset(%{
        user_id: customer.id,
        brand_id: "brand-1",
        brand_name: "Fresh Mart",
        subtotal: "6.98",
        delivery_fee: "2.00",
        service_fee: "1.00",
        tax: "0.56",
        tip: "0.00",
        total_amount: "10.54",
        delivery_address: %{"street" => "1 Main St", "city" => "DC"},
        items_snapshot: [Items.new_line(%{"name" => "Milk", "price" => 3.49, "qty" => 2})],
        status: "confirmed"
      })
      |> Repo.insert!()

    {:ok, conn: login(conn, admin), order: order, customer: customer}
  end

  test "admin sees the order and can expand it", %{conn: conn, order: order} do
    {:ok, view, html} = live(conn, ~p"/admin/orders")

    assert html =~ "Brand Orders"
    assert html =~ "Fresh Mart"
    assert html =~ "$10.54"
    # Not a grocery store: $7.00 + $0.50 × 2 units, no tip.
    assert html =~ "| Driver pay = $8.00"

    html = view |> element(~s|[phx-click="toggle"][phx-value-id="#{order.id}"]|, "Fresh Mart") |> render_click()
    assert html =~ "Milk"
    assert html =~ "1 Main St"
  end

  test "delivered without a photo: badge, filter, and the reason in the details", %{conn: conn, order: order} do
    order
    |> Ecto.Changeset.change(
      status: "completed",
      delivery_proof_note: "By the side door",
      delivery_no_photo_reason: "camera_broken"
    )
    |> Repo.update!()

    {:ok, view, html} = live(conn, ~p"/admin/orders")
    assert html =~ "No photo – needs review"

    html = view |> element("form") |> render_change(%{"status" => "needs_review", "type" => ""})
    assert html =~ "Fresh Mart"

    html = view |> element(~s|[phx-click="toggle"][phx-value-id="#{order.id}"]|, "Fresh Mart") |> render_click()
    assert html =~ "Proof of delivery"
    assert html =~ "By the side door"
    assert html =~ "camera_broken"
  end

  test "non-admins are sent home", %{customer: customer} do
    conn = login(build_conn(), customer)
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/orders")
  end

  test "cancel asks first, then cancels the order", %{conn: conn, order: order} do
    {:ok, view, _html} = live(conn, ~p"/admin/orders")

    view
    |> form("#status-form-#{order.id}-0", %{order_id: order.id, status: "cancelled"})
    |> render_change()

    assert has_element?(view, "#status-confirm", "Cancel this order?")
    assert Repo.get!(Order, order.id).status == "confirmed"

    view |> form("#status-confirm", %{reason: "test"}) |> render_submit()

    refute has_element?(view, "#status-confirm")
    assert Repo.get!(Order, order.id).status == "cancelled"
  end

  test "delete removes an unclaimed order", %{conn: conn, order: order} do
    {:ok, view, _html} = live(conn, ~p"/admin/orders")

    view |> element(~s|button[phx-click="delete"][phx-value-id="#{order.id}"]|) |> render_click()

    refute render(view) =~ "Fresh Mart"
    assert Repo.get(Order, order.id) == nil
  end

  test "send text msg switch is saved", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/orders")

    view |> element(~s|button[phx-click="toggle_send_text"]|) |> render_click()

    assert get_in(Udo.Personalize.get(), ["adminOrders", "sendTextMsg"]) == true
  end

  test "an open order with no driver for 10+ minutes gets the red tag; Re-send all asks, then sends", ctx do
    %{conn: conn, order: order} = ctx
    long_ago = NaiveDateTime.utc_now() |> NaiveDateTime.add(-15 * 60, :second) |> NaiveDateTime.truncate(:second)
    offered = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
    order |> Ecto.Changeset.change(inserted_at: long_ago, last_offered_at: offered) |> Repo.update!()

    {:ok, view, html} = live(conn, ~p"/admin/orders")
    assert html =~ "No driver · 15 min"
    assert has_element?(view, ~s|[phx-click="resend_one"][phx-value-id="#{order.id}"]|)

    html = view |> element(~s|[phx-click="resend_all_ask"]|) |> render_click()
    assert html =~ "Re-send 1 open order to 0 online drivers?"

    Udo.Orders.subscribe_offers()
    view |> element(~s|#resend-confirm [phx-click="resend_all"]|) |> render_click()
    order_id = order.id
    assert_receive {:offer, %{offer_id: ^order_id}}
    assert render(view) =~ "Re-sent 1 open order."
  end
end
