defmodule UdoWeb.AdminReferralsLiveTest do
  use UdoWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Accounts.User
  alias Udo.Admin.AdminProfile
  alias Udo.Referrals.Referral
  alias Udo.Repo

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  defp person!(attrs) do
    user = user!()
    Repo.insert!(struct(%AdminProfile{id: user.id}, attrs))
    user
  end

  defp referral!(referrer, referred, attrs \\ %{}) do
    %Referral{}
    |> Referral.create_changeset(
      Map.merge(
        %{
          referrer_id: referrer.id,
          referred_id: referred.id,
          code_used: referrer.referral_code,
          referrer_role: :restaurant,
          referred_role: :customer,
          source: :link
        },
        attrs
      )
    )
    |> Repo.insert!()
  end

  setup %{conn: conn} do
    admin = person!(%{first_name: "Ada", roles: ["admin"]})
    joe = person!(%{first_name: "Joe", last_name: "Pizza", roles: ["restaurant-owner"]})
    cara = person!(%{first_name: "Cara", last_name: "Lee", email: "cara@example.com"})
    dan = person!(%{first_name: "Dan", is_provider: true})

    referral!(joe, cara)
    referral!(joe, dan, %{referred_role: :driver, status: :qualified})

    %{conn: login(conn, admin), admin: admin, joe: joe, cara: cara, dan: dan}
  end

  test "non-admins are sent away, and can't download the CSV" do
    customer = person!(%{first_name: "Nope"})
    conn = login(build_conn(), customer)

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/refer")
    assert get(conn, ~p"/admin/refer/export.csv").status == 403
    assert get(build_conn(), ~p"/admin/refer/export.csv").status == 403
  end

  test "lists users with their code and counts", %{conn: conn, joe: joe} do
    {:ok, view, _html} = live(conn, ~p"/admin/refer?q=Joe")
    html = render(view)

    assert html =~ "Joe Pizza"
    assert html =~ joe.referral_code
    assert html =~ "Restaurant → Customer: 1"
    assert html =~ "Restaurant → Driver: 1"
  end

  test "search by name, email, phone and code", %{conn: conn, joe: joe, cara: cara} do
    for q <- ["pizza", "cara@example", String.slice(cara.phone, 2, 6), String.downcase(joe.referral_code)] do
      {:ok, _view, html} = live(conn, ~p"/admin/refer?#{%{q: q}}")
      assert html =~ "Joe Pizza" or html =~ "Cara Lee", "no match for #{q}"
    end

    {:ok, _view, html} = live(conn, ~p"/admin/refer?q=nobody-at-all")
    assert html =~ "No users found."
  end

  test "filters: role and has referrals", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/refer?role=driver")
    assert html =~ "Dan"
    refute html =~ "Joe Pizza"

    {:ok, _view, html} = live(conn, ~p"/admin/refer?has_referrals=true")
    assert html =~ "Joe Pizza"
    refute html =~ "Cara Lee"
  end

  test "detail shows who referred them and who they referred", %{conn: conn, joe: joe} do
    {:ok, _view, html} = live(conn, ~p"/admin/refer/#{joe.id}")
    assert html =~ "People they referred (2)"
    assert html =~ "Cara Lee"
    assert html =~ "/r/" <> joe.referral_code
  end

  test "rejecting a referral needs a note, saves it and logs it", %{conn: conn, joe: joe, cara: cara} do
    referral = Repo.get_by!(Referral, referred_id: cara.id)
    {:ok, view, _html} = live(conn, ~p"/admin/refer/#{joe.id}")

    render_click(view, "open_action", %{"kind" => "reject", "referral_id" => to_string(referral.id)})
    assert render_submit(view, "submit_action", %{"note" => " "}) =~ "Please add a note."

    log =
      capture_log(fn ->
        render_submit(view, "submit_action", %{"note" => "same household"})
      end)

    assert log =~ "[referrals]"
    assert log =~ "action=reject"
    referral = Repo.reload!(referral)
    assert referral.status == :rejected
    assert referral.note =~ "same household"
    assert referral.reviewed_by
  end

  test "admin changes a code: old one becomes previous_code", %{conn: conn, joe: joe} do
    {:ok, view, _html} = live(conn, ~p"/admin/refer/#{joe.id}")
    render_click(view, "open_action", %{"kind" => "change_code"})

    assert render_submit(view, "submit_action", %{"code" => "admin", "note" => "x"}) =~ "reserved"

    log = capture_log(fn -> render_submit(view, "submit_action", %{"code" => "joes-pizza", "note" => "asked by owner"}) end)
    assert log =~ "action=change_code"

    user = Repo.get!(User, joe.id)
    assert user.referral_code == "JOES-PIZZA"
    assert user.previous_code == joe.referral_code
  end

  test "CSV export has a header and the rows", %{conn: conn} do
    body = conn |> get(~p"/admin/refer/export.csv?q=Joe") |> response(200)
    assert body =~ ~s("name","role","code")
    assert body =~ ~s("Joe Pizza","restaurant")
  end
end
