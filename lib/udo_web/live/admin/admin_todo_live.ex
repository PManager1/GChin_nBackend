defmodule UdoWeb.AdminTodoLive do
  use UdoWeb, :live_view

  import Ecto.Query, only: [from: 2]

  alias Udo.{Metadata, Repo}

  # /a/todo — the admins' todo list, under five headings: High, Mid, Low, Ideas,
  # and Pre-Launch Checklist at the bottom.
  # Saved in the `metadata` table as one row (id and type "admin_todo"):
  #   data = %{"prelaunch" => [item, ...], "high" => [...], "mid" => [...], "low" => [...], "ideas" => [...]}
  # A heading missing from an older row reads as an empty list.
  #   item = %{"id" => ..., "text" => ..., "done" => false, "at" => ISO 8601 time}
  # The order of each list is the order on screen, open tasks first and done tasks
  # at the bottom (kept that way on every save). Tasks are dragged with the
  # .SortableTodos hook below.

  on_mount {UdoWeb.AdminLive, :require_admin}

  @row_id "admin_todo"
  @levels ~w(high mid low ideas prelaunch)
  @text_max 500

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Todo · Admin",
       levels: @levels,
       lists: load(),
       # Heading whose "add task" box is open, and the task being edited.
       adding: nil,
       editing: nil,
       error: nil,
       # Bumped after each add, so the add box comes back empty.
       add_count: 0
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_event("show_add", %{"level" => level}, socket) when level in @levels do
    {:noreply, assign(socket, adding: level, editing: nil, error: nil)}
  end

  def handle_event("cancel_add", _params, socket) do
    {:noreply, assign(socket, adding: nil, error: nil)}
  end

  def handle_event("add", %{"level" => level, "text" => text}, socket) when level in @levels do
    case parse_text(text) do
      {:ok, text} ->
        item = %{
          "id" => Metadata.new_id(),
          "text" => text,
          "done" => false,
          "at" => DateTime.utc_now() |> DateTime.to_iso8601()
        }

        {:noreply,
         socket
         |> apply_change(&Map.update!(&1, level, fn items -> items ++ [item] end))
         |> update(:add_count, &(&1 + 1))}

      {:error, message} ->
        {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    {:noreply, apply_change(socket, &toggle(&1, id))}
  end

  def handle_event("start_edit", %{"id" => id}, socket) do
    {:noreply, assign(socket, editing: id, adding: nil, error: nil)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: nil, error: nil)}
  end

  def handle_event("edit", %{"item_id" => id, "text" => text}, socket) do
    case parse_text(text) do
      {:ok, text} ->
        {:noreply,
         socket
         |> apply_change(&map_item(&1, id, fn item -> Map.put(item, "text", text) end))
         |> assign(editing: nil)}

      {:error, message} ->
        {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    {:noreply,
     apply_change(socket, fn lists ->
       Map.new(lists, fn {level, items} -> {level, Enum.reject(items, &(&1["id"] == id))} end)
     end)}
  end

  # Sent by the .SortableTodos hook after a drag: %{"prelaunch" => [ids], "high" => [ids], ...}.
  def handle_event("reorder", params, socket) when is_map(params) do
    {:noreply, apply_change(socket, &reorder(&1, params))}
  end

  # New lists from the ids the browser sent. Unknown or repeated ids are skipped.
  # A saved task the browser left out (say another admin just added it) stays at the
  # end of its old list, so a drag never loses a task.
  defp reorder(lists, params) do
    by_id = for {_level, items} <- lists, item <- items, into: %{}, do: {item["id"], item}

    placed =
      for level <- @levels,
          id <- List.wrap(params[level]),
          is_binary(id) and Map.has_key?(by_id, id),
          do: {level, id}

    placed = Enum.uniq_by(placed, &elem(&1, 1))
    placed_ids = MapSet.new(placed, &elem(&1, 1))

    Map.new(@levels, fn level ->
      moved = for {^level, id} <- placed, do: by_id[id]
      kept = Enum.reject(lists[level], &MapSet.member?(placed_ids, &1["id"]))
      {level, moved ++ kept}
    end)
  end

  # Ticked: the task goes to the very bottom of its list. Unticked: it goes to the
  # end of the open tasks (done_last/1 moves it up there).
  defp toggle(lists, id) do
    Map.new(lists, fn {level, items} ->
      case Enum.find(items, &(&1["id"] == id)) do
        nil ->
          {level, items}

        item ->
          {level, Enum.reject(items, &(&1["id"] == id)) ++ [Map.put(item, "done", !item["done"])]}
      end
    end)
  end

  # Open tasks first, done tasks after, each group keeping its order.
  defp done_last(items) do
    {done, open} = Enum.split_with(items, & &1["done"])
    open ++ done
  end

  defp map_item(lists, id, fun) do
    Map.new(lists, fn {level, items} ->
      {level, Enum.map(items, &if(&1["id"] == id, do: fun.(&1), else: &1))}
    end)
  end

  defp parse_text(text) do
    text = text |> to_string() |> String.trim()

    cond do
      text == "" -> {:error, "Type a task first."}
      String.length(text) > @text_max -> {:error, "Max #{@text_max} characters."}
      true -> {:ok, text}
    end
  end

  defp apply_change(socket, fun) do
    case change(fun) do
      {:ok, lists} ->
        assign(socket, lists: lists, error: nil)

      {:error, _reason} ->
        socket
        |> assign(lists: load())
        |> put_flash(:error, "Could not save the todo list. Try again.")
    end
  end

  # Reads the row (locked, so two admins saving at once don't undo each other),
  # applies `fun` to the lists and saves. Makes the row on the first save.
  defp change(fun) do
    Repo.transaction(fn ->
      row = Repo.one(from(m in Metadata, where: m.id == ^@row_id, lock: "FOR UPDATE"))

      lists =
        normalize(row && row.data)
        |> fun.()
        |> Map.new(fn {level, items} -> {level, done_last(items)} end)

      changeset =
        if row,
          do: Metadata.changeset(row, %{data: lists}),
          else: Metadata.changeset(%Metadata{}, %{id: @row_id, type: @row_id, data: lists})

      case Repo.insert_or_update(changeset) do
        {:ok, row} -> normalize(row.data)
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp load do
    case Repo.get(Metadata, @row_id) do
      nil -> normalize(nil)
      row -> normalize(row.data)
    end
  end

  defp normalize(data), do: Map.new(@levels, &{&1, List.wrap((data || %{})[&1])})

  defp label("prelaunch"), do: "Pre-Launch Checklist"
  defp label("high"), do: "High"
  defp label("mid"), do: "Mid"
  defp label("low"), do: "Low"
  defp label("ideas"), do: "Ideas"

  defp head_class("prelaunch"), do: "bg-indigo-50 text-indigo-700"
  defp head_class("high"), do: "bg-red-50 text-red-700"
  defp head_class("mid"), do: "bg-amber-50 text-amber-700"
  defp head_class("low"), do: "bg-gray-50 text-gray-700"
  defp head_class("ideas"), do: "bg-sky-50 text-sky-700"

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">✅ Todo</h1>
      </div>
      <p class="text-sm text-gray-500 mb-6">
        Drag a task up or down, or into another heading. Click a task to edit it.
      </p>

      <div id="todo-board" phx-hook=".SortableTodos" class="space-y-6">
        <section
          :for={level <- @levels}
          id={"todo-#{level}"}
          data-level={level}
          class="bg-white rounded-xl border border-gray-200"
        >
          <div class={[
            "flex items-center justify-between px-4 py-3 rounded-t-xl border-b border-gray-100",
            head_class(level)
          ]}>
            <h2 class="font-semibold">{label(level)}</h2>
            <span class="text-xs font-medium">{length(@lists[level])}</span>
          </div>

          <form
            :if={@adding == level}
            id={"todo-add-#{level}"}
            phx-submit="add"
            class="px-4 py-2 border-b border-gray-100"
          >
            <input type="hidden" name="level" value={level} />
            <div class="flex items-center gap-2">
              <input
                id={"todo-add-text-#{@add_count}"}
                name="text"
                placeholder="New task, then press Enter"
                maxlength="500"
                phx-mounted={JS.focus()}
                phx-keydown="cancel_add"
                phx-key="Escape"
                class="flex-1 rounded-lg border border-gray-300 px-2 py-1 text-sm"
              />
              <button type="submit" class="text-sm font-medium text-blue-600 hover:text-blue-800">
                Add
              </button>
              <button
                type="button"
                phx-click="cancel_add"
                class="text-sm text-gray-400 hover:text-gray-600"
              >
                Cancel
              </button>
            </div>
            <p :if={@error} class="text-xs text-red-600 mt-1">{@error}</p>
          </form>

          <div :if={@adding != level} class="flex justify-end px-4 py-2 border-b border-gray-100">
            <button
              type="button"
              phx-click="show_add"
              phx-value-level={level}
              class="text-sm font-medium text-blue-600 hover:text-blue-800"
            >
              + Add task
            </button>
          </div>

          <ul data-list class="divide-y divide-gray-100">
            <li
              :for={item <- @lists[level]}
              id={"todo-item-#{item["id"]}"}
              data-id={item["id"]}
              class="flex items-center gap-3 px-4 py-2 bg-white"
            >
              <span class="cursor-grab select-none text-gray-300" title="Drag to move">⋮⋮</span>
              <input
                type="checkbox"
                checked={item["done"]}
                phx-click="toggle"
                phx-value-id={item["id"]}
                class="w-4 h-4 rounded border-gray-300"
                aria-label="Done"
              />
              <form
                :if={@editing == item["id"]}
                id={"todo-edit-#{item["id"]}"}
                phx-submit="edit"
                class="flex-1"
              >
                <input type="hidden" name="item_id" value={item["id"]} />
                <input
                  id={"todo-edit-text-#{item["id"]}"}
                  name="text"
                  value={item["text"]}
                  maxlength="500"
                  phx-mounted={JS.focus()}
                  phx-keydown="cancel_edit"
                  phx-key="Escape"
                  class="w-full rounded-lg border border-gray-300 px-2 py-1 text-sm"
                />
                <p :if={@error} class="text-xs text-red-600 mt-1">{@error}</p>
              </form>
              <span
                :if={@editing != item["id"]}
                phx-click="start_edit"
                phx-value-id={item["id"]}
                class={[
                  "flex-1 text-sm cursor-text break-words",
                  item["done"] && "line-through text-gray-400"
                ]}
              >
                {item["text"]}
              </span>
              <button
                type="button"
                data-copy={item["text"]}
                class="text-gray-300 hover:text-gray-700 transition"
                title="Copy text"
                aria-label="Copy task text"
              >
                <.icon name="hero-clipboard-document" class="w-4 h-4" />
              </button>
              <button
                type="button"
                phx-click="delete"
                phx-value-id={item["id"]}
                data-confirm="Delete this task?"
                class="text-gray-300 hover:text-red-600 transition"
                aria-label="Delete task"
              >
                ✕
              </button>
            </li>
          </ul>

          <p :if={@lists[level] == [] and @adding != level} class="px-4 py-3 text-sm text-gray-400">
            No tasks
          </p>
        </section>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".SortableTodos">
      // Plain browser drag-and-drop (like .SortableCards on /a). Each heading is a
      // <section data-level>, its tasks are <li data-id> inside its [data-list].
      // A task can go up, down, or into another heading (empty ones too).
      // After a drop, all the lists are sent to the server, which saves them.
      export default {
        mounted() {
          let dragged = null

          // Only drag when the press isn't on a form field, button or link.
          this.el.addEventListener("pointerdown", e => {
            const row = e.target.closest("[data-id]")
            if (row) row.draggable = !e.target.closest("input, textarea, select, button, a, form")
          })

          this.el.addEventListener("dragstart", e => {
            dragged = e.target.closest("[data-id]")
            if (!dragged) return
            e.dataTransfer.effectAllowed = "move"
            dragged.classList.add("opacity-40")
          })

          this.el.addEventListener("dragover", e => {
            if (!dragged) return
            const section = e.target.closest("[data-level]")
            if (!section) return
            e.preventDefault()
            const list = section.querySelector("[data-list]")
            const over = e.target.closest("[data-id]")
            if (over && over !== dragged && over.parentElement === list) {
              const box = over.getBoundingClientRect()
              list.insertBefore(dragged, e.clientY > box.top + box.height / 2 ? over.nextSibling : over)
            } else if (!over && dragged.parentElement !== list) {
              list.appendChild(dragged)
            }
          })

          // Copy button: put the task text on the clipboard, show a check for a moment.
          this.el.addEventListener("click", e => {
            const btn = e.target.closest("[data-copy]")
            if (!btn) return
            navigator.clipboard.writeText(btn.dataset.copy).then(() => {
              btn.classList.add("text-green-600")
              setTimeout(() => btn.classList.remove("text-green-600"), 1000)
            })
          })

          this.el.addEventListener("drop", e => e.preventDefault())

          this.el.addEventListener("dragend", () => {
            if (!dragged) return
            dragged.classList.remove("opacity-40")
            dragged.draggable = false
            dragged = null
            const order = {}
            this.el.querySelectorAll("[data-level]").forEach(section => {
              order[section.dataset.level] =
                [...section.querySelectorAll("[data-list] > [data-id]")].map(row => row.dataset.id)
            })
            this.pushEvent("reorder", order)
          })
        }
      }
    </script>
    """
  end
end
