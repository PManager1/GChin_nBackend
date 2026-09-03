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
        %{id: "1h-1", range: "5:00 PM – 6:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-2", range: "6:00 PM – 7:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-3", range: "7:00 PM – 8:00 PM", price: 2.99, discount: 2.0},
        %{id: "1h-4", range: "8:00 PM – 9:00 PM", price: 2.99, discount: 2.0}
      ]
    }
  ]


  @day_names ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  @months ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

  @impl true
  def mount(_params, _session, socket) do
    current_user = socket.assigns[:current_user]
    user_id = if current_user, do: current_user.id || current_user["id"], else: nil
    dates = for i <- 0..6, do: Date.add(Date.utc_today(), i)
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
        error: auth_error
      )

    {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end



  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, cart_count: 0, current_address: nil, current_user: nil), layout: {UdoWeb.Layouts, :app}}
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



    @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-8">
      <div class="flex items-center justify-between mb-2">
        <div class="flex items-center gap-3">
          <h1 class="text-2xl font-bold text-gray-900">Delivery Availability</h1>
          <div class="flex gap-1 text-gray-400">
            <button class="p-1 hover:text-black">&lt;</button>
            <button class="p-1 hover:text-black">&gt;</button>
          </div>
        </div>

        <div class="flex items-center gap-3">
          <span class="text-sm text-gray-600">Default max/slot:</span>
          <input type="number" value={@default_capacity} name="default_capacity" class="w-16 px-3 py-1.5 border border-gray-300 rounded-lg text-sm text-center" />
          <button type="button" class="bg-orange-500 hover:bg-orange-600 text-white px-4 py-1.5 rounded-lg text-sm font-semibold transition">Save</button>
        </div>
      </div>
      <p class="text-sm text-gray-500 mb-6">Select multiple time slots across different days.</p>

      <!-- 4-Column Day Grid -->
      <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
        <div :for={day <- @days} class="bg-white border border-gray-200 rounded-xl p-4 shadow-sm">
          <div class="font-bold text-gray-900 mb-1">{day.date}</div>
          <div class="text-xs text-gray-400 mb-4">Pick any time slots</div>

          <div class="text-xs font-semibold text-gray-500 uppercase tracking-wider mb-2">3-hour windows</div>
          <div class="space-y-2 mb-6">
            <div :for={slot <- day.three_hour} class="flex items-center justify-between border border-gray-300 rounded-lg p-2 text-xs">
              <span class="font-medium text-gray-800">{slot}</span>
              <input type="number" value="1" class="w-12 px-2 py-1 border border-gray-300 rounded text-center text-xs" />
            </div>
          </div>

          <div class="flex items-center justify-between mb-2">
            <span class="text-xs font-semibold text-gray-500 uppercase tracking-wider">1-hour windows</span>
            <span class="bg-red-600 text-white text-[10px] font-bold px-1.5 py-0.5 rounded">SALE</span>
          </div>
          <div class="space-y-2">
            <div :for={slot <- day.one_hour} class="flex items-center justify-between border border-gray-300 rounded-lg p-2 text-xs">
              <div>
                <span class="font-medium text-gray-800 block">{slot}</span>
                <span class="text-[10px] text-gray-500">$2.99</span>
              </div>
              <input type="number" value="1" class="w-12 px-2 py-1 border border-gray-300 rounded text-center text-xs" />
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

end












# defmodule UdoWeb.AvailabilityLive do
#   use UdoWeb, :live_view


#   alias Udo.AvailabilityAPI

#   @slot_groups [
#     %{
#       title: "3-hour windows",
#       discount: false,
#       slots: [
#         %{id: "3h-1", range: "7:00 AM – 10:00 AM"},
#         %{id: "3h-2", range: "10:00 AM – 1:00 PM"},
#         %{id: "3h-3", range: "1:00 PM – 4:00 PM"},
#         %{id: "3h-4", range: "4:00 PM – 7:00 PM"},
#         %{id: "3h-5", range: "7:00 PM – 10:00 PM"}
#       ]
#     },
#     %{
#       title: "1-hour windows",
#       discount: true,
#       slots: [
#         %{id: "1h-1", range: "5:00 PM – 6:00 PM", price: 2.99, discount: 2.0},
#         %{id: "1h-2", range: "6:00 PM – 7:00 PM", price: 2.99, discount: 2.0},
#         %{id: "1h-3", range: "7:00 PM – 8:00 PM", price: 2.99, discount: 2.0},
#         %{id: "1h-4", range: "8:00 PM – 9:00 PM", price: 2.99, discount: 2.0}
#       ]
#     }
#   ]

#   @day_names ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
#   @months ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

#   @impl true
#   def mount(_params, _session, socket) do
#     current_user = socket.assigns[:current_user]
#     user_id = if current_user, do: current_user.id || current_user["id"], else: nil
#     dates = for i <- 0..6, do: Date.add(Date.utc_today(), i)
#     auth_error = if is_nil(user_id) or user_id == "", do: "Not authenticated", else: ""

#     # Fetch existing availability for this user if logged in
#     existing_records = if user_id, do: AvailabilityAPI.fetch_availability(user_id), else: []

#     # Map existing database rows back into the UI's selected MapSet and capacities map
#     {initial_selected, initial_capacities} =
#       Enum.reduce(existing_records, {MapSet.new(), %{}}, fn record, {sel_acc, cap_acc} ->
#         # Find which index (0 to 6) this record's date corresponds to in our current dates window
#         case Enum.find_index(dates, &(to_string(&1) == to_string(record.date))) do
#           nil ->
#             {sel_acc, cap_acc}

#           idx ->
#             key = "#{idx}:#{record.slot_id}"
#             {MapSet.put(sel_acc, key), Map.put(cap_acc, key, record.max_capacity)}
#         end
#       end)

#     socket =
#       socket
#       |> assign(
#         user_id: user_id,
#         slot_groups: @slot_groups,
#         day_names: @day_names,
#         months: @months,
#         dates: dates,
#         start: 0,
#         visible_count: 4,
#         selected: initial_selected,
#         capacities: initial_capacities,
#         default_capacity: 1,
#         booked: %{},
#         loading: false,
#         saving: false,
#         saved_msg: "",
#         error: auth_error
#       )

#     {:ok, socket}
#   end

#   @impl true
#   def handle_event("prev_days", _, socket) do
#     new_start = max(0, socket.assigns.start - socket.assigns.visible_count)
#     {:noreply, assign(socket, start: new_start)}
#   end

#   @impl true
#   def handle_event("next_days", _, socket) do
#     max_start = max(0, length(socket.assigns.dates) - socket.assigns.visible_count)
#     new_start = min(max_start, socket.assigns.start + socket.assigns.visible_count)
#     {:noreply, assign(socket, start: new_start)}
#   end

#   @impl true
#   def handle_event("toggle_slot", %{"idx" => idx, "slot" => slot_id}, socket) do
#     key = "#{idx}:#{slot_id}"
#     selected = socket.assigns.selected

#     new_selected =
#       if MapSet.member?(selected, key),
#         do: MapSet.delete(selected, key),
#         else: MapSet.put(selected, key)

#     {:noreply, assign(socket, selected: new_selected)}
#   end

#   @impl true
#   def handle_event("update_capacity", %{"idx" => idx, "slot" => slot_id, "value" => val}, socket) do
#     key = "#{idx}:#{slot_id}"
#     capacities = socket.assigns.capacities

#     new_capacities =
#       if val == "",
#         do: Map.delete(capacities, key),
#         else: Map.put(capacities, key, String.to_integer(val))

#     {:noreply, assign(socket, capacities: new_capacities)}
#   end

#   @impl true
#   def handle_event("update_default_capacity", %{"default_capacity" => val}, socket) do
#     cap =
#       case Integer.parse(val) do
#         {num, _} when num > 0 -> num
#         _ -> 1
#       end

#     {:noreply, assign(socket, default_capacity: cap)}
#   end

#   @impl true
#   def handle_event("save", _, socket) do
#     user_id = socket.assigns.user_id
#     selected = socket.assigns.selected
#     capacities = socket.assigns.capacities
#     dates = socket.assigns.dates
#     default_capacity = socket.assigns.default_capacity
#     slot_groups = socket.assigns.slot_groups

#     if is_nil(user_id) or user_id == "" do
#       {:noreply, assign(socket, saving: false, saved_msg: "", error: "Not authenticated")}
#     else
#       socket = assign(socket, saving: true, saved_msg: "", error: "")

#       items =
#         MapSet.to_list(selected)
#         |> Enum.map(fn key ->
#           [idx_str, slot_id] = String.split(key, ":")
#           idx = String.to_integer(idx_str)
#           date = Enum.at(dates, idx)
#           {start_time, end_time} = get_slot_times(slot_id, slot_groups)
#           cap = Map.get(capacities, key) || default_capacity

#           %{
#             "date" => Date.to_string(date),
#             "slotId" => slot_id,
#             "startTime" => start_time,
#             "endTime" => end_time,
#             "maxCapacity" => max(cap, 1)
#           }
#         end)

#       if length(items) == 0 do
#         {:noreply,
#          assign(socket,
#            saving: false,
#            saved_msg: "Please select at least one time slot.",
#            error: ""
#          )}
#       else
#         case AvailabilityAPI.save_availability(user_id, items) do
#           {:ok, _count} ->
#             {:noreply,
#              assign(socket, saving: false, saved_msg: "Successfully saved to database!")}

#           {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
#             msg = format_changeset_errors(changeset)
#             {:noreply, assign(socket, saving: false, saved_msg: "", error: msg)}

#           {:error, reason} ->
#             {:noreply,
#              assign(socket,
#                saving: false,
#                saved_msg: "",
#                error: "Failed to save: #{inspect(reason)}"
#              )}
#         end
#       end
#     end
#   end

#   # -- Internal helpers --

#   defp get_slot_times(slot_id, slot_groups) do
#     Enum.reduce(slot_groups, nil, fn group, acc ->
#       case Enum.find(group.slots, &(&1.id == slot_id)) do
#         nil -> acc
#         slot -> parse_range(slot.range)
#       end
#     end) || {"", ""}
#   end

#   defp parse_range(range) do
#     [start | rest] = String.split(range, ~r{\s+[–—-]+\s+}, trim: true)
#     end_time = Enum.join(rest, " – ")
#     {String.trim(start), String.trim(end_time)}
#   end

#   defp format_changeset_errors(changeset) do
#     Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
#       Enum.reduce(opts, msg, fn {key, value}, acc ->
#         String.replace(acc, "{#{key}}", to_string(value))
#       end)
#     end)
#     |> Enum.map(fn {_field, msg} -> msg end)
#     |> Enum.join("; ")
#   end
# end
