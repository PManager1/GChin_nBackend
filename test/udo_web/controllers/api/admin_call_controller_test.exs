defmodule UdoWeb.Api.AdminCallControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]
  import Udo.PickingFixtures, only: [admin!: 1]

  alias Udo.{Call, Calls, Repo}

  defp authed(conn, user) do
    put_req_header(
      conn,
      "authorization",
      "Bearer " <> Udo.Accounts.generate_user_session_token(user)
    )
  end

  defp call!(attrs \\ %{}) do
    {:ok, call} =
      Calls.create(
        Map.merge(%{"restaurant_name" => "Taco Spot", "phone" => "2025550147"}, attrs),
        nil
      )

    call
  end

  setup %{conn: conn} do
    {:ok, conn: authed(conn, admin!("Jay"))}
  end

  test "every endpoint refuses no token (401) and non-admins (403)" do
    id = call!().id
    user = user!()

    for {method, path} <- [
          {:get, "/api/v1/a/calls"},
          {:get, "/api/v1/a/calls/follow-ups"},
          {:get, "/api/v1/a/calls/#{id}"},
          {:post, "/api/v1/a/calls"},
          {:patch, "/api/v1/a/calls/#{id}"},
          {:post, "/api/v1/a/calls/#{id}/log"},
          {:post, "/api/v1/a/calls/#{id}/comments"},
          {:delete, "/api/v1/a/calls/#{id}"},
          {:post, "/api/v1/a/calls/#{id}/restore"}
        ] do
      assert build_conn() |> dispatch(@endpoint, method, path, %{}) |> json_response(401)

      assert %{"error" => "Admins only"} =
               build_conn()
               |> authed(user)
               |> dispatch(@endpoint, method, path, %{})
               |> json_response(403)
    end

    assert Repo.get!(Call, id).deleted_at == nil
  end

  test "POST creates with camelCase keys and warns about a duplicate phone", %{conn: conn} do
    first = call!(%{"restaurant_name" => "Pho 99"})

    body = %{
      "restaurantName" => "Pho 99 Arlington",
      "contactName" => "Maria",
      "phone" => "+12025550147",
      "priority" => "high",
      "tags" => ["hot_lead"],
      "comment" => "first call"
    }

    assert %{"data" => data, "warnings" => [%{"type" => "duplicate_phone", "matches" => [match]}]} =
             conn |> post(~p"/api/v1/a/calls", body) |> json_response(201)

    assert %{
             "restaurantName" => "Pho 99 Arlington",
             "contactName" => "Maria",
             "phone" => "2025550147",
             "priority" => "high",
             "status" => "new",
             "callCount" => 0,
             "followUpAt" => nil,
             "comments" => [%{"text" => "first call", "byName" => "Jay"}]
           } = data

    assert match["id"] == first.id
  end

  test "POST with Call back and no date gives a readable 422", %{conn: conn} do
    assert %{"errors" => %{"followUpAt" => ["is needed for Call back"]}} =
             conn
             |> post(~p"/api/v1/a/calls", %{"restaurantName" => "X", "status" => "follow_up"})
             |> json_response(422)
  end

  test "GET list shows every status, filters, sorts and pages", %{conn: conn} do
    call!(%{"restaurant_name" => "Bravo"})
    call!(%{"restaurant_name" => "Alpha", "priority" => "high"})
    call!(%{"restaurant_name" => "Closed", "status" => "do_not_call"})

    assert %{"data" => rows, "total" => 3, "page" => 1, "perPage" => 50} =
             conn |> get(~p"/api/v1/a/calls?sort=name&dir=asc") |> json_response(200)

    assert Enum.map(rows, & &1["restaurantName"]) == ["Alpha", "Bravo", "Closed"]

    assert %{"data" => [%{"restaurantName" => "Alpha"}]} =
             conn |> get(~p"/api/v1/a/calls?priority=high") |> json_response(200)

    assert %{"data" => [_], "total" => 3} =
             conn |> get(~p"/api/v1/a/calls?perPage=1&page=2") |> json_response(200)
  end

  test "GET follow-ups returns the three groups", %{conn: conn} do
    now = DateTime.utc_now()

    call!(%{
      "restaurant_name" => "Late",
      "status" => "follow_up",
      "follow_up_at" => DateTime.add(now, -3600, :second)
    })

    assert %{
             "data" => %{
               "overdue" => [%{"restaurantName" => "Late"}],
               "today" => [],
               "upcoming" => []
             }
           } =
             conn |> get(~p"/api/v1/a/calls/follow-ups") |> json_response(200)
  end

  test "GET one, PATCH, log, comment, delete and restore", %{conn: conn} do
    call = call!()

    assert %{"data" => %{"id" => id}} =
             conn |> get(~p"/api/v1/a/calls/#{call.id}") |> json_response(200)

    assert id == call.id
    assert conn |> get(~p"/api/v1/a/calls/not-a-uuid") |> json_response(404)
    assert conn |> get(~p"/api/v1/a/calls/#{Ecto.UUID.generate()}") |> json_response(404)

    assert %{"data" => %{"status" => "interested", "followUpAt" => "2026-12-01T14:00:00.000000Z"}} =
             conn
             |> patch(~p"/api/v1/a/calls/#{call.id}", %{
               "status" => "interested",
               "followUpAt" => "2026-12-01T14:00:00Z"
             })
             |> json_response(200)

    assert %{
             "data" => %{
               "callCount" => 1,
               "lastCalledAt" => called,
               "comments" => [%{"text" => "no answer"}]
             }
           } =
             conn
             |> post(~p"/api/v1/a/calls/#{call.id}/log", %{
               "status" => "no_answer",
               "comment" => "no answer"
             })
             |> json_response(200)

    assert called

    assert %{"data" => %{"comments" => [%{"text" => "try at 3", "byName" => "Jay"}, _]}} =
             conn
             |> post(~p"/api/v1/a/calls/#{call.id}/comments", %{"text" => "try at 3"})
             |> json_response(200)

    assert %{"error" => _} =
             conn
             |> post(~p"/api/v1/a/calls/#{call.id}/comments", %{"text" => " "})
             |> json_response(422)

    assert %{"data" => %{"deletedAt" => deleted}} =
             conn |> delete(~p"/api/v1/a/calls/#{call.id}") |> json_response(200)

    assert deleted
    assert %{"total" => 0} = conn |> get(~p"/api/v1/a/calls") |> json_response(200)

    assert %{"data" => %{"deletedAt" => nil}} =
             conn |> post(~p"/api/v1/a/calls/#{call.id}/restore") |> json_response(200)
  end
end
