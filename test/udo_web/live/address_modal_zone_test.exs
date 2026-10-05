defmodule UdoWeb.AddressModalZoneTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ZoneFixtures

  alias Udo.Repo

  # Hosts the modal on its own, the way HeaderComponent mounts it.
  defmodule Host do
    use Phoenix.LiveView

    def mount(_params, %{"user_id" => user_id}, socket),
      do: {:ok, assign(socket, user_id: user_id)}

    def render(assigns) do
      ~H"""
      <.live_component
        module={UdoWeb.AddressModal}
        id="address-modal"
        open={true}
        current_user_id={@user_id}
        saved_addresses={[]}
      />
      """
    end

    def handle_info(_msg, socket), do: {:noreply, socket}
  end

  setup do
    dc_polygon!()
    stub_google()
    user = user!(%{email: "jay@example.com"})
    {:ok, user: user}
  end

  defp open_modal(conn, user) do
    {:ok, view, _html} = live_isolated(conn, Host, session: %{"user_id" => user.id})
    view
  end

  defp search_and_pick(view, place_id) do
    view |> form("form[role=search]", %{query: "2325 Hollins"}) |> render_change()
    view |> element("button[phx-value-place_id=#{place_id}]") |> render_click()
  end

  test "out-of-zone pick swaps to the waitlist panel, then joins once", %{conn: conn, user: user} do
    view = open_modal(conn, user)
    html = search_and_pick(view, "baltimore")

    assert html =~ "We&#39;re not in Baltimore yet"
    assert html =~ "We&#39;re starting in Washington, DC"
    assert html =~ "jay@example.com"
    assert has_element?(view, "#zone-heading")

    html = view |> form("#zone-panel-out_of_zone form") |> render_submit()
    assert html =~ "You&#39;re on the list"

    [entry] = Repo.all(Udo.ZoneInterest)

    assert %{city: "Baltimore", zip_code: "21230", email: "jay@example.com", latitude: 39.2847} =
             entry

    # Same area again: no second ask, no second row
    view = open_modal(conn, user)
    assert search_and_pick(view, "baltimore") =~ "You&#39;re already on the list for Baltimore"
    assert Repo.aggregate(Udo.ZoneInterest, :count) == 1
  end

  test "Notify me is disabled until the contact is valid", %{conn: conn} do
    user = user!()
    view = open_modal(conn, Repo.update!(Ecto.Changeset.change(user, phone: nil)))
    search_and_pick(view, "baltimore")

    assert has_element?(view, "button[type=submit][disabled]", "Notify me")
    view |> form("#zone-panel-out_of_zone form", %{contact: "jay@"}) |> render_change()
    assert has_element?(view, "button[type=submit][disabled]")
    view |> form("#zone-panel-out_of_zone form", %{contact: "jay@example.com"}) |> render_change()
    refute has_element?(view, "button[type=submit][disabled]")
  end

  test "Try a different address goes back to search", %{conn: conn, user: user} do
    view = open_modal(conn, user)
    search_and_pick(view, "baltimore")

    html = view |> element("button", "Try a different address") |> render_click()
    assert html =~ "Search or enter a new address"
    refute has_element?(view, "#zone-heading")
  end

  test "in-zone pick continues to the type step and saves with coordinates", %{
    conn: conn,
    user: user
  } do
    view = open_modal(conn, user)
    assert search_and_pick(view, "dc") =~ "Address type"

    view |> element("button", "Next") |> render_click()
    view |> element("button", "Save address") |> render_click()

    [address] = Udo.Addresses.list_user_addresses(user.id)
    assert {address.latitude, address.longitude} == white_house()
  end

  test "paused service shows the paused copy", %{conn: conn, user: user} do
    Repo.delete_all(Udo.Metadata)
    view = open_modal(conn, user)
    html = search_and_pick(view, "dc")

    assert html =~ "We&#39;re paused for now"
    assert html =~ "We&#39;re not taking orders right now"
  end
end
