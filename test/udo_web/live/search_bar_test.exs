defmodule UdoWeb.SearchBarTest do
  use UdoWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Udo.Accounts.User
  alias Udo.Brands.Brand
  alias Udo.Repo
  alias Udo.Search.{SearchBrandVisit, SearchQuery}

  defmodule Host do
    use Phoenix.LiveView

    def mount(_params, session, socket) do
      {:ok, Phoenix.Component.assign(socket, user_id: session["user_id"])}
    end

    def render(assigns) do
      ~H"""
      <.live_component module={UdoWeb.SearchBar} id="search-bar" current_user_id={@user_id} />
      """
    end
  end

  defp brand!(name, attrs \\ %{}) do
    %Brand{}
    |> Brand.changeset(
      Map.merge(%{id: Brand.new_id(), name: name, brand_type: "restaurant"}, attrs)
    )
    |> Repo.insert!()
  end

  defp user! do
    Repo.insert!(%User{
      id: Ecto.UUID.generate(),
      phone: "+1555#{System.unique_integer([:positive])}"
    })
  end

  defp mount_bar(conn, user \\ nil) do
    {:ok, view, _html} = live_isolated(conn, Host, session: %{"user_id" => user && user.id})
    view
  end

  defp type(view, q), do: view |> element("form") |> render_change(%{"q" => q})

  test "autocompletes brands, separator- and plural-insensitive", %{conn: conn} do
    brand!("Chick-fil-A")
    brand!("Joe's Pizza", %{tags: ["pizza"]})
    view = mount_bar(conn)

    assert type(view, "chick fil a") =~ "Chick-fil-A"

    html = type(view, "pizzas")
    assert html =~ "Joe&#39;s Pizza"
    refute html =~ "Chick-fil-A"
  end

  test "signed out: selecting a store navigates without recording history", %{conn: conn} do
    b = brand!("Chick-fil-A")
    view = mount_bar(conn)
    type(view, "chick")

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element("button[phx-value-id='#{b.id}']") |> render_click()

    assert to == "/gstore/#{b.id}"
    assert Repo.aggregate(SearchBrandVisit, :count) == 0
    assert Repo.aggregate(SearchQuery, :count) == 0
  end

  test "signed in: selecting a store records the visit and query, then shows it as history",
       %{conn: conn} do
    user = user!()
    b = brand!("Chick-fil-A")
    view = mount_bar(conn, user)
    type(view, "chick")

    assert {:error, {:live_redirect, %{to: "/gstore/" <> _}}} =
             view |> element("button[phx-value-id='#{b.id}']") |> render_click()

    assert [%SearchBrandVisit{brand_id: brand_id}] = Repo.all(SearchBrandVisit)
    assert brand_id == b.id
    assert [%SearchQuery{query: "chick"}] = Repo.all(SearchQuery)

    view = mount_bar(conn, user)
    html = view |> element("input[name=q]") |> render_focus()
    assert html =~ "Recent searches"
    assert html =~ "Recently visited"
    assert html =~ "Chick-fil-A"
  end

  test "a one-letter query doesn't block recording the visit", %{conn: conn} do
    user = user!()
    b = brand!("Chick-fil-A")
    view = mount_bar(conn, user)
    type(view, "c")
    view |> element("input[name=q]") |> render_focus()
    type(view, "ch")

    view |> element("button[phx-value-id='#{b.id}']") |> render_click()
    assert Repo.aggregate(SearchBrandVisit, :count) == 1
  end

  test "Enter opens the top match", %{conn: conn} do
    b = brand!("Chick-fil-A")
    view = mount_bar(conn, user!())

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element("form") |> render_submit(%{"q" => "chick fil a"})

    assert to == "/gstore/#{b.id}"
  end

  test "clear history empties the dropdown", %{conn: conn} do
    user = user!()
    {:ok, _} = Udo.Search.record_history(user.id, "pizza", nil)
    view = mount_bar(conn, user)

    assert view |> element("input[name=q]") |> render_focus() =~ "pizza"
    html = view |> element("button", "Clear search history") |> render_click()
    refute html =~ "pizza"
    assert Repo.aggregate(SearchQuery, :count) == 0
  end
end
