defmodule Udo.CallsTest do
  use Udo.DataCase, async: true

  import Udo.PickingFixtures, only: [admin!: 1]

  alias Udo.{Call, Calls, Lead, Repo}

  defp call!(attrs \\ %{}) do
    {:ok, call} = Calls.create(Map.merge(%{"restaurant_name" => "Taco Spot"}, attrs), nil)
    call
  end

  setup do
    {:ok, admin: admin!("Jay")}
  end

  describe "create / update / soft delete / restore" do
    test "creates with defaults, clean phone and a first comment", %{admin: admin} do
      {:ok, call} =
        Calls.create(
          %{
            "restaurant_name" => " Pho 99 ",
            "phone" => "+1 (202) 555-0147",
            "comment" => "Owner out till 3"
          },
          admin
        )

      assert call.restaurant_name == "Pho 99"
      assert call.phone == "2025550147"
      assert call.status == "new"
      assert call.priority == "medium"
      assert call.call_count == 0
      assert [%{"by_name" => "Jay", "text" => "Owner out till 3", "by" => by}] = call.comments
      assert by == admin.id
    end

    test "refuses a bad phone, status, priority or tag" do
      assert {:error, cs} = Calls.create(%{"restaurant_name" => "X", "phone" => "123"}, nil)
      assert %{phone: [_]} = errors_on(cs)
      assert {:error, cs} = Calls.create(%{"restaurant_name" => "X", "status" => "maybe"}, nil)
      assert %{status: [_]} = errors_on(cs)
      assert {:error, cs} = Calls.create(%{"restaurant_name" => "X", "priority" => "urgent"}, nil)
      assert %{priority: [_]} = errors_on(cs)
      assert {:error, cs} = Calls.create(%{"restaurant_name" => "X", "tags" => ["vip"]}, nil)
      assert %{tags: [_]} = errors_on(cs)
      assert {:error, cs} = Calls.create(%{}, nil)
      assert %{restaurant_name: [_]} = errors_on(cs)
    end

    test "update, soft delete and restore" do
      call = call!()

      {:ok, call} =
        Calls.update(call, %{"priority" => "high", "tags" => ["hot_lead", "uses_doordash"]})

      assert call.priority == "high"
      assert call.tags == ["hot_lead", "uses_doordash"]

      {:ok, call} = Calls.soft_delete(call)
      assert call.deleted_at
      assert {[], 0} = Calls.list()
      assert {[%{id: id}], 1} = Calls.list(%{"deleted" => "1"})
      assert id == call.id

      {:ok, call} = Calls.restore(call)
      refute call.deleted_at
      assert {[_], 1} = Calls.list()
    end
  end

  describe "follow-up dates" do
    test "\"Call back\" without a date is refused" do
      assert {:error, cs} = Calls.update(call!(), %{"status" => "follow_up"})
      assert %{follow_up_at: ["is needed for Call back"]} = errors_on(cs)
    end

    test "other open statuses may have a date; closed ones and Signed up clear it" do
      at = DateTime.add(DateTime.utc_now(), 3600, :second)
      {:ok, call} = Calls.update(call!(), %{"status" => "interested", "follow_up_at" => at})
      assert call.follow_up_at

      {:ok, call} = Calls.update(call, %{"status" => "left_voicemail"})
      assert call.follow_up_at

      for status <- ~w(not_interested wrong_number do_not_call signed_up) do
        {:ok, c} = Calls.update(call, %{"status" => status})
        assert is_nil(c.follow_up_at), status
      end
    end

    test "presets are worked out in New York time" do
      # 7:30pm in New York (EDT, UTC-4)
      now = ~U[2026-10-15 23:30:00.000000Z]
      assert Calls.preset("tomorrow_10am", now) == ~U[2026-10-16 14:00:00.000000Z]
      assert Calls.preset("in_3_days", now) == ~U[2026-10-18 14:00:00.000000Z]
      assert Calls.preset("next_week", now) == ~U[2026-10-22 14:00:00.000000Z]
      assert Calls.preset("later_today", now) == ~U[2026-10-16 02:30:00.000000Z]
      # Winter (EST, UTC-5)
      assert Calls.preset("tomorrow_10am", ~U[2026-12-01 18:00:00Z]) ==
               ~U[2026-12-02 15:00:00.000000Z]

      assert Calls.ny_local_to_utc("2026-12-01T09:00") == ~U[2026-12-01 14:00:00.000000Z]
      assert Calls.ny_local_to_utc("not a date") == nil
    end

    test "due_follow_ups groups by New York day" do
      # 9pm in New York on Oct 15 = 01:00Z on Oct 16. Midnight in New York = 04:00Z.
      now = ~U[2026-10-16 01:00:00.000000Z]

      overdue =
        call!(%{
          "restaurant_name" => "Overdue",
          "status" => "follow_up",
          "follow_up_at" => ~U[2026-10-15 20:00:00Z]
        })

      today =
        call!(%{
          "restaurant_name" => "Today",
          "status" => "follow_up",
          "follow_up_at" => ~U[2026-10-16 03:30:00Z]
        })

      upcoming =
        call!(%{
          "restaurant_name" => "Upcoming",
          "status" => "interested",
          "follow_up_at" => ~U[2026-10-16 04:30:00Z]
        })

      _none = call!(%{"restaurant_name" => "No date"})

      gone =
        call!(%{
          "restaurant_name" => "Deleted",
          "status" => "follow_up",
          "follow_up_at" => ~U[2026-10-15 20:00:00Z]
        })

      Calls.soft_delete(gone)

      assert %{overdue: [o], today: [t], upcoming: [u]} = Calls.due_follow_ups(now)
      assert {o.id, t.id, u.id} == {overdue.id, today.id, upcoming.id}
      assert Calls.follow_up_count(now) == 2
    end
  end

  describe "log_call and comments" do
    test "log_call bumps the count, sets last called and adds the comment on top", %{admin: admin} do
      {:ok, call} = Calls.create(%{"restaurant_name" => "Pho 99", "comment" => "first"}, admin)
      at = DateTime.add(DateTime.utc_now(), 86_400, :second)

      {:ok, call} =
        Calls.log_call(
          call,
          %{
            "status" => "follow_up",
            "follow_up_at" => at,
            "tags" => ["owner_spoke"],
            "comment" => "call after 3pm"
          },
          admin
        )

      assert call.call_count == 1
      assert call.last_called_at
      assert call.status == "follow_up"
      assert call.tags == ["owner_spoke"]

      assert [%{"text" => "call after 3pm", "by_name" => "Jay"}, %{"text" => "first"}] =
               call.comments

      {:ok, call} = Calls.log_call(call, %{"status" => "no_answer"}, admin)
      assert call.call_count == 2
      assert length(call.comments) == 2
    end

    test "log_call with Call back and no date saves nothing", %{admin: admin} do
      call = call!()

      assert {:error, %Ecto.Changeset{}} =
               Calls.log_call(call, %{"status" => "follow_up", "comment" => "x"}, admin)

      assert Repo.get!(Call, call.id).call_count == 0
    end

    test "add_comment keeps older comments and refuses blank text", %{admin: admin} do
      call = call!()
      {:ok, call} = Calls.add_comment(call, "one", admin)
      {:ok, call} = Calls.add_comment(call, "two", admin)
      assert Enum.map(call.comments, & &1["text"]) == ["two", "one"]
      assert {:error, :blank} = Calls.add_comment(call, "   ", admin)
    end

    test "edit_latest_comment changes the newest comment's text only", %{admin: admin} do
      call = call!()
      {:ok, call} = Calls.add_comment(call, "one", admin)
      {:ok, call} = Calls.add_comment(call, "two", admin)
      [latest, _] = call.comments

      {:ok, edited} = Calls.edit_latest_comment(call, " two, fixed ", latest["at"], admin)
      assert Enum.map(edited.comments, & &1["text"]) == ["two, fixed", "one"]
      [new_latest, _] = edited.comments
      assert new_latest["at"] == latest["at"]
      assert new_latest["by"] == latest["by"]
      assert new_latest["edited_at"]

      # Blank or unchanged text changes nothing.
      {:ok, same} = Calls.edit_latest_comment(edited, "  ", latest["at"], admin)
      assert same.comments == edited.comments
      {:ok, same} = Calls.edit_latest_comment(edited, "two, fixed", latest["at"], admin)
      assert same.comments == edited.comments
    end

    test "edit_latest_comment adds when there is no comment or a newer one came in", %{
      admin: admin
    } do
      call = call!()
      {:ok, call} = Calls.edit_latest_comment(call, "first", nil, admin)
      assert Enum.map(call.comments, & &1["text"]) == ["first"]

      # The modal opened on "first", then someone logged "newer": nothing is overwritten.
      [opened] = call.comments
      {:ok, call} = Calls.add_comment(call, "newer", admin)
      {:ok, call} = Calls.edit_latest_comment(call, "from modal", opened["at"], admin)
      assert Enum.map(call.comments, & &1["text"]) == ["from modal", "newer", "first"]
    end

    test "the commenter's name falls back to Admin" do
      assert Calls.admin_name(nil) == "Admin"
      assert Calls.admin_name(Udo.ChatFixtures.user!()) == "Admin"
    end
  end

  test "a phone already in calls or leads is a warning, not a block" do
    first = call!(%{"restaurant_name" => "Pho 99", "phone" => "2025550147"})

    Repo.insert!(%Lead{
      source: "manual",
      kind: "restaurant",
      name: "Pho owner",
      phone: "2025550147"
    })

    {:ok, second} =
      Calls.create(%{"restaurant_name" => "Pho 99 again", "phone" => "(202) 555-0147"}, nil)

    matches = Calls.phone_matches(second.phone, second.id)
    assert %{type: "call", id: first.id, name: "Pho 99"} in matches
    assert Enum.any?(matches, &(&1.type == "lead" and &1.name == "Pho owner"))
    assert Calls.phone_matches(nil) == []
  end

  describe "list" do
    test "every status stays listed; only deleted rows are left out" do
      open = call!(%{"restaurant_name" => "Open"})
      closed = call!(%{"restaurant_name" => "Closed", "status" => "do_not_call"})
      signed = call!(%{"restaurant_name" => "Signed", "status" => "signed_up"})
      gone = call!(%{"restaurant_name" => "Gone"})
      Calls.soft_delete(gone)

      ids = fn {rows, _} -> rows |> Enum.map(& &1.id) |> Enum.sort() end
      assert ids.(Calls.list()) == Enum.sort([open.id, closed.id, signed.id])
      assert ids.(Calls.list(%{"status" => "do_not_call"})) == [closed.id]
    end

    test "filters by priority, tag, city and search" do
      a =
        call!(%{
          "restaurant_name" => "Pho 99",
          "priority" => "high",
          "tags" => ["hot_lead"],
          "city" => "Arlington",
          "phone" => "2025550147"
        })

      _b = call!(%{"restaurant_name" => "Taco Spot", "city" => "Reston"})

      for filters <- [
            %{"priority" => "high"},
            %{"tag" => "hot_lead"},
            %{"city" => "arlington"},
            %{"q" => "pho"},
            %{"q" => "555-0147"}
          ] do
        assert {[%{id: id}], 1} = Calls.list(filters), inspect(filters)
        assert id == a.id
      end
    end

    test "search also matches contact, city, zip and comment text" do
      a =
        call!(%{
          "restaurant_name" => "Pho 99",
          "contact_name" => "Maria",
          "city" => "Arlington",
          "zip" => "22201"
        })

      {:ok, a} = Calls.add_comment(a, "Owner wants a demo Friday", nil)
      call!(%{"restaurant_name" => "Taco Spot", "city" => "Reston", "phone" => "7035550199"})

      for q <- ["maria", "arling", "22201", "demo friday"] do
        assert {[%{id: id}], 1} = Calls.list(%{"q" => q}), q
        assert id == a.id
      end

      # Search works together with the other filters.
      assert {[], 0} = Calls.list(%{"q" => "maria", "city" => "Reston"})
    end

    test "sorts by name, priority and follow-up; pages" do
      call!(%{"restaurant_name" => "b", "priority" => "low"})

      call!(%{
        "restaurant_name" => "A",
        "priority" => "high",
        "status" => "interested",
        "follow_up_at" => ~U[2026-10-20 14:00:00Z]
      })

      call!(%{"restaurant_name" => "c", "priority" => "medium"})

      names = fn sort ->
        sort |> then(&Calls.list(%{}, &1)) |> elem(0) |> Enum.map(& &1.restaurant_name)
      end

      assert names.({"name", :asc}) == ["A", "b", "c"]
      assert names.({"name", :desc}) == ["c", "b", "A"]
      assert names.({"priority", :asc}) == ["A", "c", "b"]
      assert hd(names.({"follow_up", :asc})) == "A"

      assert {[_], 3} = Calls.list(%{}, {"name", :asc}, page: 2, per_page: 2)
    end
  end
end
