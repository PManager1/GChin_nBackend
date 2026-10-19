defmodule UdoWeb.AdminUsersLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0, order!: 1]

  alias Udo.Admin.AdminProfile
  alias Udo.Admin.AdminUsers
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  defp profile!(user, attrs) do
    Repo.insert!(struct(%AdminProfile{id: user.id}, attrs))
  end

  defp open_card(view, id),
    do: view |> element(~s|[phx-click="toggle"][phx-value-id="#{id}"]|) |> render_click()

  setup %{conn: conn} do
    admin = user!()
    profile!(admin, roles: ["admin"], first_name: "Ada", last_name: "Admin")

    customer = user!()

    profile!(customer,
      first_name: "Cara",
      last_name: "Customer",
      email: "cara@example.com",
      roles: ["user"],
      role: "user",
      account_status: "active",
      referral_code: "CARA123"
    )

    {:ok, conn: login(conn, admin), admin: admin, customer: customer}
  end

  test "admin sees the list and can expand a user", %{conn: conn, customer: customer} do
    {:ok, view, html} = live(conn, ~p"/a/users")

    assert html =~ "Cara Customer"
    assert html =~ "cara@example.com"

    html = open_card(view, customer.id)
    assert html =~ "CARA123"
    assert html =~ "Save Roles"
    assert html =~ "No saved addresses"
  end

  test "closed cards say Manage (not on your own) and the role box is easy to find",
       %{conn: conn, admin: admin, customer: customer} do
    {:ok, view, _html} = live(conn, ~p"/a/users")

    assert has_element?(view, ~s|[phx-value-id="#{customer.id}"]|, "Manage")
    refute has_element?(view, ~s|[phx-value-id="#{admin.id}"]|, "Manage")

    html = open_card(view, customer.id)
    assert html =~ "Change role"
  end

  test "saved addresses are folded behind a count", %{conn: conn, customer: customer} do
    Udo.ZoneFixtures.legacy_address!(customer, "123 Fold St")
    {:ok, view, _html} = live(conn, ~p"/a/users")

    open_card(view, customer.id)
    assert has_element?(view, "details summary", "Show addresses (1)")
    assert has_element?(view, "details", "123 Fold St")
  end

  test "non-admins are sent home", %{customer: customer} do
    conn = login(build_conn(), customer)
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/users")
  end

  test "search filters the list", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/users")

    html = view |> element("form[phx-change=search]") |> render_change(%{"q" => "cara"})
    assert html =~ "Cara Customer"
    refute html =~ "Ada Admin"
  end

  test "saving roles updates the DB and the page", %{conn: conn, customer: customer} do
    {:ok, view, _html} = live(conn, ~p"/a/users")
    open_card(view, customer.id)

    view |> element(~s|[phx-click="toggle_role"][phx-value-role="tester"]|) |> render_click()
    html = view |> element(~s|[phx-click="save_roles"]|) |> render_click()

    assert html =~ "Roles saved"
    assert html =~ ~r/bg-pink-50 text-pink-700[^>]*>\s*tester/
    assert Repo.get(AdminProfile, customer.id).roles == ["user", "tester"]
  end

  test "the last role can't be removed", %{conn: conn, customer: customer} do
    {:ok, view, _html} = live(conn, ~p"/a/users")
    open_card(view, customer.id)

    # Even a hand-made event for the only role leaves it checked.
    render_click(view, "toggle_role", %{"role" => "user"})
    render_click(view, "toggle_role", %{"role" => "superuser"})
    view |> element(~s|[phx-click="save_roles"]|) |> render_click()

    assert Repo.get(AdminProfile, customer.id).roles == ["user"]
  end

  test "changing status updates the DB and the page", %{conn: conn, customer: customer} do
    {:ok, view, _html} = live(conn, ~p"/a/users")
    open_card(view, customer.id)

    html =
      view
      |> element(~s|[phx-click="set_status"][phx-value-status="deactivated"]|)
      |> render_click()

    assert html =~ "Account status updated"
    assert html =~ "Deactivated"
    assert Repo.get(AdminProfile, customer.id).account_status == "deactivated"
  end

  test "admin can't change or delete their own account", %{conn: conn, admin: admin} do
    {:ok, view, _html} = live(conn, ~p"/a/users")
    html = open_card(view, admin.id)

    assert html =~ "This is your own account"
    refute has_element?(view, ~s|[phx-click="save_roles"]|)

    # Hand-made events are refused by the server too.
    render_click(view, "toggle_role", %{"role" => "admin"})
    html = render_click(view, "save_roles", %{"id" => admin.id})
    assert html =~ "can&#39;t change your own roles"

    render_click(view, "set_status", %{"id" => admin.id, "status" => "deactivated"})
    render_click(view, "delete", %{"id" => admin.id})

    profile = Repo.get(AdminProfile, admin.id)
    assert profile.roles == ["admin"]
    assert profile.account_status == nil
  end

  test "deleting a user removes them", %{conn: conn, customer: customer} do
    {:ok, view, _html} = live(conn, ~p"/a/users")
    open_card(view, customer.id)

    html = view |> element(~s|[phx-click="delete"][phx-value-id="#{customer.id}"]|) |> render_click()

    assert html =~ "User deleted"
    refute html =~ "Cara Customer"
    refute Repo.get(AdminProfile, customer.id)
  end

  test "a user with orders can't be deleted and gets a clear message",
       %{conn: conn, customer: customer} do
    order!(customer)
    {:ok, view, _html} = live(conn, ~p"/a/users")
    open_card(view, customer.id)

    html = view |> element(~s|[phx-click="delete"][phx-value-id="#{customer.id}"]|) |> render_click()

    assert html =~ "has orders or messages"
    assert Repo.get(AdminProfile, customer.id)
  end

  test "load more shows the next page", %{conn: conn} do
    for i <- 1..50, do: profile!(user!(), first_name: "Bulk#{i}", last_name: "User")

    {:ok, view, html} = live(conn, ~p"/a/users")
    assert html =~ "Load more"

    html = view |> element(~s|[phx-click="load_more"]|) |> render_click()
    refute html =~ "Load more"
    assert html =~ "52 Users"
  end

  describe "AdminUsers.update_roles/2" do
    test "rejects empty and unknown roles, saves lowercase", %{customer: customer} do
      assert {:error, :invalid_roles} = AdminUsers.update_roles(customer.id, [])
      assert {:error, :invalid_roles} = AdminUsers.update_roles(customer.id, ["superuser"])
      assert {:ok, profile} = AdminUsers.update_roles(customer.id, ["Tester", "tester", "driver"])
      assert profile.roles == ["tester", "driver"]
      assert profile.role == "tester"
    end
  end
end
