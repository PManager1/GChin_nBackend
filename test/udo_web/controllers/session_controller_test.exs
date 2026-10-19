defmodule UdoWeb.SessionControllerTest do
  use UdoWeb.ConnCase, async: false

  alias UdoWeb.SessionController
  alias Udo.Repo

  defp login_token!(user) do
    token = "t-" <> Integer.to_string(System.unique_integer([:positive]))

    Repo.insert!(%Udo.Auth.LoginToken{
      token: token,
      user_id: user.id,
      expires_at: DateTime.utc_now() |> DateTime.add(60) |> DateTime.truncate(:second)
    })

    token
  end

  defp user! do
    digits = "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))
    Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+1" <> digits})
  end

  test "a restaurant owner lands on /merchant, everyone else on the home page", %{conn: conn} do
    customer = user!()
    assert conn |> post(~p"/session", %{login_token: login_token!(customer)}) |> redirected_to() == "/?signed_in=phone"

    owner = user!()

    Repo.insert!(%Udo.Brands.Brand{id: Udo.Brands.Brand.new_id(), name: "Pho", brand_type: "restaurant", is_active: false, owner_user_id: owner.id})

    assert build_conn() |> post(~p"/session", %{login_token: login_token!(owner)}) |> redirected_to() == "/merchant?signed_in=phone"
  end

  test "return_to wins when it stays on this site", %{conn: conn} do
    user = user!()
    conn = post(conn, ~p"/session", %{login_token: login_token!(user), return_to: "/merchant?claim=abc"})
    assert redirected_to(conn) == "/merchant?claim=abc&signed_in=phone"

    conn = build_conn() |> post(~p"/session", %{login_token: login_token!(user), return_to: "//evil.com"})
    assert redirected_to(conn) == "/?signed_in=phone"
  end

  test "safe_return_to/1 refuses anything that could leave the site" do
    assert SessionController.safe_return_to("/merchant?claim=x") == "/merchant?claim=x"

    for bad <- ["//evil.com", "/\\evil.com", "https://evil.com", "evil.com", "/\nx", "", nil] do
      assert SessionController.safe_return_to(bad) == nil, inspect(bad)
    end
  end

  test "logging out can come back to the same link (Switch account)", %{conn: conn} do
    assert conn |> delete(~p"/session", %{return_to: "/merchant?claim=abc"}) |> redirected_to() == "/merchant?claim=abc"
    assert build_conn() |> delete(~p"/session", %{return_to: "//evil.com"}) |> redirected_to() == "/"
  end
end
