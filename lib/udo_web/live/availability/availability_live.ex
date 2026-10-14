defmodule UdoWeb.AvailabilityLive do
  use UdoWeb, :live_view

  alias Udo.AvailabilityAPI


  @slot_groups [
    %{
      title: "3-hour windows",
      discount: false,
      slots: [
        %{id: "3h-1", range: "7:00 AM – 10:00 AM"},
        %{id: "3h-2", range: "10:00 AM – 1:00 PM"},
        %{id: "3h-3", range: "1:00 PM – 4:00 PM"},
        %{id: "3h-4", range: "4:00 PM – 7:00 PM"},
        %{id: "3h-5", range: "7:00 PM – 10:00 PM"}
      ]
    },
    %{
      title: "1-hour windows",
      discount: true,
      slots: [
        %{id: "1h-1", range: "7:00 AM – 8:00 AM", price: 2.99, discount: 2.0},
        %{id: "1h-2", range: "8:00 AM – 9:00 AM", price: 2.99, discount: 2.0},
        %{id: "1h-3", range: "9:00 AM – 10:00 AM", price: 2.99, discount: 2.0},
        %{id: "1h-4", range: "10:00 AM – 11:00 AM", price: 2.99, discount: 2.0},
        %{id: "1h-5", range: "11:00 AM – 12:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-6", range: "12:00 PM – 1:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-7", range: "1:00 PM – 2:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-8", range: "2:00 PM – 3:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-9", range: "3:00 PM – 4:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-10", range: "4:00 PM – 5:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-11", range: "5:00 PM – 6:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-12", range: "6:00 PM – 7:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-13", range: "7:00 PM – 8:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-14", range: "8:00 PM – 9:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-15", range: "9:00 PM – 10:00 PM", price: 2.99, discount: 2.0}
      ]
    }
  ]


  @day_names ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  @months ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

  @impl true
  def mount(_params, _session, socket) do
    current_user = socket.assigns[:current_user]
    user_id = if current_user, do: current_user.id || current_user["id"], else: nil
    # dates = for i <- 0..6, do: Date.add(Date.utc_today(), i)
    # TO THIS (90 days in advance):
    dates = for i <- 0..89, do: Date.add(Date.utc_today(), i)
    auth_error = if is_nil(user_id) or user_id == "", do: "Not authenticated", else: ""

    # Fetch existing availability for this user if logged in
    existing_records = if user_id, do: AvailabilityAPI.fetch_availability(user_id), else: []

    # Map existing database rows back into the UI's selected MapSet and capacities map
    {initial_selected, initial_capacities} =
      Enum.reduce(existing_records, {MapSet.new(), %{}}, fn record, {sel_acc, cap_acc} ->
        # Find which index (0 to 6) this record's date corresponds to in our current dates window
        case Enum.find_index(dates, &(to_string(&1) == to_string(record.date))) do
          nil ->
            {sel_acc, cap_acc}

          idx ->
            key = "#{idx}:#{record.slot_id}"
            {MapSet.put(sel_acc, key), Map.put(cap_acc, key, record.max_capacity)}
        end
      end)

    socket =
      socket
      |> assign(
        user_id: user_id,
        slot_groups: @slot_groups,
        day_names: @day_names,
        months: @months,
        dates: dates,
        start: 0,
        visible_count: 4,
        selected: initial_selected,
        capacities: initial_capacities,
        default_capacity: 1,
        booked: %{},
        loading: false,
        saving: false,
        saved_msg: "",
        error: auth_error,
        full_bleed: true
      )

    {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("prev_days", _, socket) do
    new_start = max(0, socket.assigns.start - socket.assigns.visible_count)
    {:noreply, assign(socket, start: new_start)}
  end

  @impl true
  def handle_event("next_days", _, socket) do
    max_start = max(0, length(socket.assigns.dates) - socket.assigns.visible_count)
    new_start = min(max_start, socket.assigns.start + socket.assigns.visible_count)
    {:noreply, assign(socket, start: new_start)}
  end

  @impl true
  def handle_event("toggle_slot", %{"idx" => idx, "slot" => slot_id}, socket) do
    key = "#{idx}:#{slot_id}"
    selected = socket.assigns.selected

    new_selected =
      if MapSet.member?(selected, key),
        do: MapSet.delete(selected, key),
        else: MapSet.put(selected, key)

    {:noreply, assign(socket, selected: new_selected)}
  end

  @impl true
  def handle_event("update_capacity", %{"idx" => idx, "slot" => slot_id, "value" => val}, socket) do
    key = "#{idx}:#{slot_id}"
    capacities = socket.assigns.capacities

    new_capacities =
      if val == "",
        do: Map.delete(capacities, key),
        else: Map.put(capacities, key, String.to_integer(val))

    {:noreply, assign(socket, capacities: new_capacities)}
  end

  @impl true
  def handle_event("update_default_capacity", %{"default_capacity" => val}, socket) do
    cap =
      case Integer.parse(val) do
        {num, _} when num > 0 -> num
        _ -> 1
      end

    {:noreply, assign(socket, default_capacity: cap)}
  end

  @impl true
  def handle_event("save", _, socket) do
    user_id = socket.assigns.user_id
    selected = socket.assigns.selected
    capacities = socket.assigns.capacities
    dates = socket.assigns.dates
    default_capacity = socket.assigns.default_capacity
    slot_groups = socket.assigns.slot_groups

    if is_nil(user_id) or user_id == "" do
      {:noreply, assign(socket, saving: false, saved_msg: "", error: "Not authenticated")}
    else
      socket = assign(socket, saving: true, saved_msg: "", error: "")

      items =
        MapSet.to_list(selected)
        |> Enum.map(fn key ->
          [idx_str, slot_id] = String.split(key, ":")
          idx = String.to_integer(idx_str)
          date = Enum.at(dates, idx)
          {start_time, end_time} = get_slot_times(slot_id, slot_groups)
          cap = Map.get(capacities, key) || default_capacity

          %{
            "date" => Date.to_string(date),
            "slotId" => slot_id,
            "startTime" => start_time,
            "endTime" => end_time,
            "maxCapacity" => max(cap, 1)
          }
        end)

      if length(items) == 0 do
        {:noreply,
         assign(socket,
           saving: false,
           saved_msg: "Please select at least one time slot.",
           error: ""
         )}
      else
        case AvailabilityAPI.save_availability(user_id, items) do
          {:ok, _count} ->
            {:noreply,
             assign(socket, saving: false, saved_msg: "Successfully saved to database!")}

          {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
            msg = format_changeset_errors(changeset)
            {:noreply, assign(socket, saving: false, saved_msg: "", error: msg)}

          {:error, reason} ->
            {:noreply,
             assign(socket,
               saving: false,
               saved_msg: "",
               error: "Failed to save: #{inspect(reason)}"
             )}
        end
      end
    end
  end

  # -- Internal helpers --

  defp get_slot_times(slot_id, slot_groups) do
    Enum.reduce(slot_groups, nil, fn group, acc ->
      case Enum.find(group.slots, &(&1.id == slot_id)) do
        nil -> acc
        slot -> parse_range(slot.range)
      end
    end) || {"", ""}
  end

  defp parse_range(range) do
    [start | rest] = String.split(range, ~r{\s+[–—-]+\s+}, trim: true)
    end_time = Enum.join(rest, " – ")
    {String.trim(start), String.trim(end_time)}
  end

  defp format_changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "{#{key}}", to_string(value))
      end)
    end)
    |> Enum.map(fn {_field, msg} -> msg end)
    |> Enum.join("; ")
  end

  defp format_selected_slot(key, dates, day_names, months, slot_groups) do
    case String.split(key, ":") do
      [idx_str, slot_id] ->
        idx = String.to_integer(idx_str)
        date = Enum.at(dates, idx)

        date_label =
          if date do
            "#{Enum.at(day_names, Date.day_of_week(date) - 1)}, #{Enum.at(months, date.month - 1)} #{date.day}"
          else
            ""
          end

        slot_label =
          Enum.find_value(slot_groups, "", fn group ->
            Enum.find_value(group.slots, fn s ->
              if s.id == slot_id, do: s.range, else: nil
            end)
          end)

        "#{date_label} · #{slot_label}"

      _ ->
        ""
    end
  end




  defp slot_count_for_day(idx, selected, slot_groups) do
    Enum.reduce(slot_groups, 0, fn group, count ->
      Enum.reduce(group.slots, count, fn slot, acc ->
        key = "#{idx}:#{slot.id}"
        if MapSet.member?(selected, key), do: acc + 1, else: acc
      end)
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50">
      <header class="z-10 border-b border-gray-200 bg-white md:sticky md:top-16">
        <div class="mx-auto flex max-w-[1536px] flex-col gap-3 px-4 py-4 sm:flex-row sm:items-center sm:justify-between sm:px-6">
          <div>
            <div class="flex items-center gap-3">
              <h1 class="text-2xl font-bold text-gray-900">Delivery Availability</h1>
              <div class="flex items-center gap-1.5">
                <button
                  phx-click="prev_days"
                  disabled={@start === 0}
                  class="flex h-8 w-8 items-center justify-center rounded-full border border-gray-200 text-gray-600 transition hover:border-gray-300 hover:bg-gray-50 active:scale-90 disabled:cursor-not-allowed disabled:opacity-40"
                >
                  <svg class="h-4 w-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7" /></svg>
                </button>
                <button
                  phx-click="next_days"
                  disabled={@start >= length(@dates) - @visible_count}
                  class="flex h-8 w-8 items-center justify-center rounded-full border border-gray-200 text-gray-600 transition hover:border-gray-300 hover:bg-gray-50 active:scale-90 disabled:cursor-not-allowed disabled:opacity-40"
                >
                  <svg class="h-4 w-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" /></svg>
                </button>
              </div>
            </div>
            <p class="text-sm text-gray-500">Select multiple time slots across different days.</p>
          </div>
          <div class="flex flex-wrap items-center gap-3">
            <form phx-change="update_default_capacity" class="flex items-center gap-2 text-sm text-gray-700">
              <span class="font-medium whitespace-nowrap">Default max/slot:</span>
              <input type="number" name="default_capacity" min="1" value={@default_capacity} class="w-16 rounded-lg border border-gray-300 px-2 py-1.5 text-sm focus:ring-2 focus:ring-orange-400 focus:outline-none" />
            </form>
            <%= if MapSet.size(@selected) > 0 do %>
              <span class="rounded-full bg-orange-100 px-3 py-1 text-sm font-semibold text-orange-700">{MapSet.size(@selected)} selected</span>
            <% end %>
            <button phx-click="save" disabled={@saving || @loading} class="cursor-pointer disabled:cursor-not-allowed rounded-lg bg-orange-500 px-5 py-2 text-sm font-semibold text-white hover:bg-orange-600 disabled:opacity-50">
              {if @saving, do: "Saving...", else: "Save"}
            </button>
          </div>
        </div>
        <%= if @saved_msg != "" do %>
          <div class="mx-auto max-w-[1536px] px-4 pb-3 text-sm text-emerald-600 sm:px-6">{@saved_msg}</div>
        <% end %>
      </header>

      <main class="mx-auto max-w-[1536px] px-0 py-6 sm:px-6 sm:py-8">
        <%= if @error != "" do %>
          <div class="bg-red-50 border border-red-200 rounded-2xl p-6 text-center">
            <p class="text-red-700 font-medium">{@error}</p>
          </div>
        <% else %>
          <%= if @loading do %>
            <div class="py-16 text-center text-gray-400">Loading saved availability…</div>
          <% else %>

          <%!-- ADD THIS SELECTED SLOTS SUMMARY CARD: --%>
            <%= if MapSet.size(@selected) > 0 do %>
              <div class="mb-6 rounded-2xl border border-gray-200 bg-white p-4 shadow-sm sm:p-6">
                <p class="text-sm font-bold text-gray-900 mb-3">
                  Selected slots ({MapSet.size(@selected)})
                </p>
                <div class="flex flex-wrap gap-2">
                  <%= for key <- MapSet.to_list(@selected) do %>
                    <div class="inline-flex items-center gap-2 rounded-full border border-orange-200 bg-orange-50 px-3.5 py-1.5 text-xs font-semibold text-orange-800">
                      <span>{format_selected_slot(key, @dates, @day_names, @months, @slot_groups)}</span>
                      <button
                        type="button"
                        phx-click="toggle_slot"
                        phx-value-idx={String.split(key, ":") |> Enum.at(0)}
                        phx-value-slot={String.split(key, ":") |> Enum.at(1)}
                        class="text-orange-400 hover:text-orange-700 font-bold ml-1 cursor-pointer"
                      >
                        ×
                      </button>
                    </div>
                  <% end %>
                </div>
              </div>
            <% end %>


            <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
              <%= for {d, v_idx} <- Enum.with_index(Enum.slice(@dates, @start, @visible_count)) do %>
                <% idx = @start + v_idx %>
                <div class="rounded-2xl border border-gray-200 bg-white p-4 sm:p-6">
                  <div class="flex items-center justify-between mb-4">
                    <div>
                      <p class="text-lg font-bold text-gray-900">
                        {Enum.at(@day_names, Date.day_of_week(d) - 1)}, {Enum.at(@months, d.month - 1)} {d.day}
                      </p>
                      <p class="text-sm text-gray-400">Pick any time slots</p>
                    </div>
                    <span class="rounded-full bg-orange-100 px-3 py-1 text-xs font-semibold text-orange-700">
                      <%= slot_count_for_day(idx, @selected, @slot_groups) %> selected
                    </span>
                  </div>

                  <%= for group <- @slot_groups do %>
                    <div class="mb-5 last:mb-0">
                      <p class="flex items-center gap-2 text-xs font-semibold text-gray-500 uppercase tracking-wider mb-3">
                        {group.title}
                        <%= if group.discount do %>
                          <span class="rounded bg-red-600 px-1.5 py-0.5 text-[10px] text-white">SALE</span>
                        <% end %>
                      </p>
                      <div class="space-y-3">
                        <%= for slot <- group.slots do %>
                          <% key = "#{idx}:#{slot.id}" %>
                          <% is_sel = MapSet.member?(@selected, key) %>
                          <div class={[
                            "rounded-xl border-2 transition cursor-pointer",
                            if(is_sel,
                              do: "border-orange-500 bg-orange-50",
                              else: "border-gray-200 bg-white hover:border-orange-300"
                            )
                          ]}>
                            <button
                              type="button"
                              phx-click="toggle_slot"
                              phx-value-idx={idx}
                              phx-value-slot={slot.id}
                              class="w-full flex items-center justify-between px-4 py-3 text-left"
                            >
                              <div class="flex-1 min-w-0">
                                <p class={[
                                  "text-sm font-medium truncate",
                                  if(is_sel, do: "text-orange-700", else: "text-black")
                                ]}>
                                  {slot.range}
                                </p>
                                <%= if Map.has_key?(slot, :price) do %>
                                  <p class={[
                                    "text-xs mt-0.5",
                                    if(is_sel, do: "text-orange-600", else: "text-gray-400")
                                  ]}>
                                    ${:erlang.float_to_binary(slot.price, decimals: 2)}
                                  </p>
                                <% end %>
                              </div>
                              <div class="flex items-center gap-2 ml-3 shrink-0">
                                <input
                                  type="number"
                                  min="1"
                                  value={Map.get(@capacities, key, "")}
                                  placeholder={to_string(@default_capacity)}
                                  phx-blur="update_capacity"
                                  phx-value-idx={idx}
                                  phx-value-slot={slot.id}
                                  name={"cap_#{idx}_#{slot.id}"}
                                  class={[
                                    "w-14 rounded-lg border px-2 py-1 text-sm text-center focus:ring-2 focus:outline-none",
                                    if(is_sel,
                                      do: "border-orange-300 bg-orange-100 text-orange-800 focus:ring-orange-400",
                                      else: "border-gray-300 bg-white text-gray-700 focus:ring-orange-400"
                                    )
                                  ]}
                                />
                                <div class={[
                                  "w-5 h-5 rounded-full border-2 flex items-center justify-center transition",
                                  if(is_sel,
                                    do: "border-orange-500 bg-orange-500",
                                    else: "border-gray-300"
                                  )
                                ]}>
                                  <%= if is_sel do %>
                                    <svg class="w-3 h-3 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="3"><path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" /></svg>
                                  <% end %>
                                </div>
                              </div>
                            </button>
                          </div>
                        <% end %>
                      </div>
                    </div>
                  <% end %>
                </div>
              <% end %>
            </div>
          <% end %>
        <% end %>
      </main>
    </div>
    """
  end

end
