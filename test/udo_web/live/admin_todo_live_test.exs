defmodule UdoWeb.AdminTodoLiveTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Admin.AdminProfile
  alias Udo.{Metadata, Repo}

  defp login(conn, user),
    do: init_test_session(conn, %{"user_token" => Udo.Accounts.generate_user_session_token(user)})

  setup %{conn: conn} do
    admin = user!()
    Repo.insert!(%AdminProfile{id: admin.id, roles: ["admin"]})
    {:ok, conn: login(conn, admin)}
  end

  defp saved, do: Repo.get!(Metadata, "admin_todo").data

  defp texts(level), do: Enum.map(saved()[level], & &1["text"])

  # Opens the heading's add box (if not open yet) and submits the text.
  defp add(view, level, text) do
    button = ~s|#todo-#{level} button[phx-click="show_add"]|
    if has_element?(view, button), do: view |> element(button) |> render_click()
    view |> form("#todo-add-#{level}", %{"text" => text}) |> render_submit()
  end

  defp id_of(level, text), do: Enum.find(saved()[level], &(&1["text"] == text))["id"]

  test "shows the High, Mid and Low headings, empty at first", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a/todo")

    assert html =~ "High"
    assert html =~ "Mid"
    assert html =~ "Low"
    assert has_element?(view, "#todo-high")
    assert has_element?(view, "#todo-mid")
    assert has_element?(view, "#todo-low")
    assert html =~ "No tasks"
  end

  test "shows the Pre-Launch Checklist heading last and saves its tasks", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a/todo")

    assert html =~ "Pre-Launch Checklist"
    assert has_element?(view, "#todo-board > section:last-of-type#todo-prelaunch")

    add(view, "prelaunch", "Test checkout on prod")
    assert texts("prelaunch") == ["Test checkout on prod"]
  end

  test "shows the Ideas heading after Low and saves its tasks", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a/todo")

    assert html =~ "Ideas"
    assert has_element?(view, "#todo-low + #todo-ideas")

    add(view, "ideas", "Loyalty stamps")
    assert texts("ideas") == ["Loyalty stamps"]
  end

  test "an older saved row without Ideas still loads", %{conn: conn} do
    Repo.insert!(%Metadata{
      id: "admin_todo",
      type: "admin_todo",
      data: %{"high" => [], "mid" => [], "low" => [], "prelaunch" => []}
    })

    {:ok, view, _html} = live(conn, ~p"/a/todo")

    add(view, "ideas", "Gift cards")
    assert texts("ideas") == ["Gift cards"]
  end

  test "an older saved row without the new heading still loads", %{conn: conn} do
    Repo.insert!(%Metadata{
      id: "admin_todo",
      type: "admin_todo",
      data: %{"high" => [], "mid" => [], "low" => []}
    })

    {:ok, view, _html} = live(conn, ~p"/a/todo")

    assert has_element?(view, "#todo-prelaunch")
    add(view, "prelaunch", "Check tax")
    assert texts("prelaunch") == ["Check tax"]
  end

  test "adds a task under a heading and saves it in the metadata table", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/todo")

    html = add(view, "mid", "  Call the bakery  ")

    assert html =~ "Call the bakery"
    assert texts("mid") == ["Call the bakery"]
    assert saved()["high"] == []
    assert [%{"done" => false, "at" => at}] = saved()["mid"]
    assert {:ok, _, _} = DateTime.from_iso8601(at)
    assert Repo.get!(Metadata, "admin_todo").type == "admin_todo"

    # The box stays open for the next one, and new tasks go at the end.
    view |> form("#todo-add-mid", %{"text" => "Second"}) |> render_submit()
    assert texts("mid") == ["Call the bakery", "Second"]

    # Still there after a reload.
    {:ok, _view, html} = live(conn, ~p"/a/todo")
    assert html =~ "Call the bakery"
  end

  test "blank text shows an error and saves nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/todo")

    html = add(view, "high", "   ")

    assert html =~ "Type a task first."
    refute Repo.get(Metadata, "admin_todo")
  end

  test "text over 500 characters is refused", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/todo")

    html = add(view, "low", String.duplicate("a", 501))

    assert html =~ "Max 500 characters."
    refute Repo.get(Metadata, "admin_todo")
  end

  test "tick done, edit and delete", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/a/todo")
    add(view, "high", "Fix the oven")
    id = id_of("high", "Fix the oven")

    view |> element(~s|#todo-item-#{id} input[type="checkbox"]|) |> render_click()
    assert [%{"done" => true}] = saved()["high"]
    assert has_element?(view, "#todo-item-#{id} .line-through")

    view |> element(~s|#todo-item-#{id} span[phx-click="start_edit"]|) |> render_click()
    view |> form("#todo-edit-#{id}", %{"text" => "Fix the big oven"}) |> render_submit()
    assert texts("high") == ["Fix the big oven"]
    refute has_element?(view, "#todo-edit-#{id}")

    # A blank edit is refused and keeps the old text.
    view |> element(~s|#todo-item-#{id} span[phx-click="start_edit"]|) |> render_click()
    html = view |> form("#todo-edit-#{id}", %{"text" => " "}) |> render_submit()
    assert html =~ "Type a task first."
    assert texts("high") == ["Fix the big oven"]

    view |> element(~s|#todo-item-#{id} button[phx-click="delete"]|) |> render_click()
    assert saved()["high"] == []
    refute has_element?(view, "#todo-item-#{id}")
  end

  describe "done tasks go to the bottom" do
    test "ticking moves a task to the bottom, unticking puts it back above the done ones",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/todo")
      for text <- ~w(A B C), do: add(view, "high", text)

      tick = fn text ->
        view
        |> element(~s|#todo-item-#{id_of("high", text)} input[type="checkbox"]|)
        |> render_click()
      end

      tick.("A")
      assert texts("high") == ["B", "C", "A"]

      tick.("B")
      assert texts("high") == ["C", "A", "B"]

      # Unticked: end of the open tasks, still above the done ones.
      tick.("A")
      assert texts("high") == ["C", "A", "B"]
      assert Enum.map(saved()["high"], & &1["done"]) == [false, false, true]

      # A new task goes above the done ones too.
      add(view, "high", "D")
      assert texts("high") == ["C", "A", "D", "B"]
    end

    test "a drag can't put a done task above an open one", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/todo")
      add(view, "low", "A")
      add(view, "low", "B")
      [a, b] = [id_of("low", "A"), id_of("low", "B")]
      view |> element(~s|#todo-item-#{a} input[type="checkbox"]|) |> render_click()

      render_hook(view, "reorder", %{"high" => [], "mid" => [], "low" => [a, b]})

      assert texts("low") == ["B", "A"]
    end
  end

  describe "reorder (drag and drop)" do
    test "moves tasks up and down and into another heading", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/todo")
      add(view, "high", "A")
      add(view, "low", "B")
      add(view, "low", "C")
      [a, b, c] = [id_of("high", "A"), id_of("low", "B"), id_of("low", "C")]

      render_hook(view, "reorder", %{"high" => [c, a], "mid" => [], "low" => [b]})

      assert texts("high") == ["C", "A"]
      assert texts("mid") == []
      assert texts("low") == ["B"]
    end

    test "skips unknown ids and keeps tasks the browser left out", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/a/todo")
      add(view, "high", "A")
      add(view, "high", "B")
      add(view, "mid", "C")
      [a, b] = [id_of("high", "A"), id_of("high", "B")]

      render_hook(view, "reorder", %{"high" => [b, "nope", b], "mid" => [a], "low" => 5})

      assert texts("high") == ["B"]
      # "C" was not in the message: kept at the end of its list.
      assert texts("mid") == ["A", "C"]
      assert texts("low") == []
    end
  end

  test "non-admins are sent away" do
    conn = login(build_conn(), user!())
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/a/todo")
  end

  test "/a has a Todo card linking here", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/a")
    assert html =~ "Todo"
    assert has_element?(view, ~s|a[href="/a/todo"]|)
  end
end
