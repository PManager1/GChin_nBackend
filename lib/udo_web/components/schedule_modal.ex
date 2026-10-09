defmodule UdoWeb.ScheduleModal do
  use UdoWeb, :live_component

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if just_opened?(socket) do
        socket
        |> fetch_schedule_data()
        |> auto_select_first_date()
      else
        socket
        |> assign_new(:available_dates, fn -> [] end)
        |> assign_new(:slots_by_date, fn -> %{} end)
        |> assign_new(:schedule_status, fn -> :idle end)
        |> assign_new(:selected_slot, fn -> nil end)
        |> assign_new(:selected_date, fn ->
          case socket.assigns[:available_dates] do
            [first_date | _] -> Date.to_string(first_date)
            _ -> nil
          end
        end)
      end

    {:ok, socket}
  end

  defp just_opened?(socket) do
    Map.get(socket.assigns, :open, false) == true and
      Map.get(socket.assigns, :schedule_status, :idle) == :idle
  end

  defp fetch_schedule_data(socket) do
    dates = Udo.AvailabilityAPI.list_available_dates()

    slots_by_date =
      Enum.into(dates, %{}, fn date ->
        slots = Udo.AvailabilityAPI.get_slots_for_date(date)

        sorted_slots = Enum.sort_by(slots, fn slot ->
          parse_time_to_minutes(slot.start_time)
        end)

        {Date.to_string(date), sorted_slots}
      end)

      first_date_str = case dates do
      [first_date | _] -> Date.to_string(first_date)
      _ -> nil
    end

    assign(socket,
      available_dates: dates,
      slots_by_date: slots_by_date,
      schedule_status: :loaded,
      selected_date: first_date_str,
      selected_slot: nil
    )
  end

  defp parse_time_to_minutes(time_str) do
    case String.split(time_str, " ") do
      [time_part, period] ->
        case String.split(time_part, ":") do
          [h_str, m_str] ->
            hours = String.to_integer(h_str)
            minutes = String.to_integer(m_str)

            adjusted_hours =
              cond do
                period == "PM" and hours != 12 -> hours + 12
                period == "AM" and hours == 12 -> 0
                true -> hours
              end

            adjusted_hours * 60 + minutes
          _ -> 0
        end
      _ -> 0
    end
  end

  defp group_slots_by_window_type(slots) do
    three_hour = Enum.filter(slots, &String.starts_with?(&1.slot_id, "3h"))
    one_hour = Enum.filter(slots, &String.starts_with?(&1.slot_id, "1h"))

    %{three_hour: three_hour, one_hour: one_hour}
  end



  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <div :if={@open} class="fixed inset-0 z-[100] flex items-center justify-center p-4"
           phx-window-keydown="close" phx-key="escape" phx-target={@myself}>
        <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>

        <div class="relative flex w-full max-w-lg max-h-[90dvh] flex-col bg-white rounded-3xl shadow-2xl overflow-hidden">
          <div class="flex flex-shrink-0 items-center justify-between px-4 py-4 sm:px-6 border-b border-gray-100">
            <h3 class="text-xl font-extrabold text-black">Schedule Delivery</h3>
            <button phx-click="close" phx-target={@myself}
              class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
              </svg>
            </button>
          </div>

          <div class="flex-1 overflow-y-auto px-4 py-6 sm:px-6">
            <p :if={@schedule_status == :loading} class="text-sm text-gray-500 text-center py-8">
              Loading available times…
            </p>

            <p :if={@schedule_status == :loaded and @available_dates == []} class="text-sm text-gray-500 text-center py-8">
              No delivery windows available right now.
            </p>

            <div :if={@schedule_status == :loaded and @available_dates != []}>
              <p class="text-sm font-bold text-gray-900 mb-2">Choose a date</p>
              <div class="flex gap-2 overflow-x-auto [scrollbar-width:none] [-ms-overflow-style:none] [&::-webkit-scrollbar]:hidden pb-2 mb-4 -mx-1 px-1">
                <button :for={date <- @available_dates} type="button"
                  phx-click="select_date" phx-value-date={Date.to_string(date)} phx-target={@myself}
                  class={["min-w-[88px] py-3 px-4 rounded-2xl border text-center transition flex-shrink-0 cursor-pointer",
                    @selected_date == Date.to_string(date) && "border-2 border-black bg-white shadow-sm" || "border border-gray-200 hover:border-gray-400 bg-white"
                  ]}>
                  <p class={["text-sm font-semibold", @selected_date == Date.to_string(date) && "text-black" || "text-gray-900"]}>
                    {Calendar.strftime(date, "%a")}
                  </p>
                  <p class="text-sm font-semibold text-black mt-0.5">
                    {Calendar.strftime(date, "%b %-d")}
                  </p>
                </button>
              </div>


               <div :if={@selected_date} class="space-y-5">
                <% day_slots = Map.get(@slots_by_date, @selected_date, []) %>
                <% grouped = group_slots_by_window_type(day_slots) %>

                <!-- 3-Hour Windows Section -->
                <div :if={grouped.three_hour != []}>
                  <p class="text-xs font-bold text-gray-900 uppercase tracking-wider mb-2">
                    3-hour windows
                  </p>
                  <div class="space-y-2">
                    <button :for={slot <- grouped.three_hour} type="button"
                      phx-click="select_slot" phx-value-slot-id={slot.slot_id} phx-target={@myself}
                      class={[
                        "w-full flex items-center justify-between px-4 py-3.5 rounded-2xl border transition text-left cursor-pointer",
                        @selected_slot == slot.slot_id && "border-orange-500 bg-orange-50/50 text-gray-900 font-semibold" || "border-gray-200 text-gray-800 hover:border-gray-300 bg-white"
                      ]}>
                      <div class="flex items-center gap-2">
                        <span class="text-sm font-semibold">{slot.start_time} – {slot.end_time}</span>
                        <span :if={Map.get(slot, :max_capacity)} class="rounded-md bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-800">
                          {slot.max_capacity} left
                        </span>
                      </div>
                      <span class={["w-5 h-5 rounded-full border-2 flex items-center justify-center flex-shrink-0 transition",
                        @selected_slot == slot.slot_id && "border-orange-500" || "border-gray-300"
                      ]}>
                        <span :if={@selected_slot == slot.slot_id} class="w-2.5 h-2.5 rounded-full bg-orange-500"></span>
                      </span>
                    </button>
                  </div>
                </div>

                <!-- 1-Hour Windows Section -->
                <div :if={grouped.one_hour != []}>
                  <p class="text-xs font-bold text-gray-900 uppercase tracking-wider mb-2">
                    1-hour windows
                  </p>
                  <div class="space-y-2">
                    <button :for={slot <- grouped.one_hour} type="button"
                      phx-click="select_slot" phx-value-slot-id={slot.slot_id} phx-target={@myself}
                      class={[
                        "w-full flex items-center justify-between px-4 py-3.5 rounded-2xl border transition text-left cursor-pointer",
                        @selected_slot == slot.slot_id && "border-orange-500 bg-orange-50/50 text-gray-900 font-semibold" || "border-gray-200 text-gray-800 hover:border-gray-300 bg-white"
                      ]}>
                      <div class="flex items-center gap-2">
                        <span class="text-sm font-semibold">{slot.start_time} – {slot.end_time}</span>
                        <span :if={Map.get(slot, :max_capacity)} class="rounded-md bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-800">
                          {slot.max_capacity} left
                        </span>
                      </div>
                      <span class={["w-5 h-5 rounded-full border-2 flex items-center justify-center flex-shrink-0 transition",
                        @selected_slot == slot.slot_id && "border-orange-500" || "border-gray-300"
                      ]}>
                        <span :if={@selected_slot == slot.slot_id} class="w-2.5 h-2.5 rounded-full bg-orange-500"></span>
                      </span>
                    </button>
                  </div>
                </div>
              </div>


            </div>
          </div>

          <div class="flex-shrink-0 px-4 pt-2 pb-4 sm:px-6 bg-white">
              <p :if={is_nil(@selected_slot)} class="text-xs font-medium text-[#B7410E] text-center mb-2">
                Please select a time window to continue
              </p>
              <button type="button" phx-click="confirm_schedule" phx-target={@myself}
                disabled={is_nil(@selected_date) or is_nil(@selected_slot)}
                class="w-full h-12 rounded-xl bg-[#B7410E] hover:bg-[#9A360B] text-white font-semibold text-sm transition disabled:opacity-40 disabled:cursor-not-allowed cursor-pointer">
                Confirm
              </button>
            </div>


        </div>
      </div>
    </div>
    """
  end



# SCHEDULE MODAL START

    @impl true
    def handle_event("close", _params, socket) do
      send_update(UdoWeb.HeaderComponent, id: "global-header", show_schedule_modal: false)
      {:noreply, socket}
    end


  def handle_event("select_date", %{"date" => date}, socket) do
    {:noreply, assign(socket, selected_date: date, selected_slot: nil)}
  end

  def handle_event("select_slot", %{"slot-id" => slot_id}, socket) do
    {:noreply, assign(socket, selected_slot: slot_id)}
  end

  # NOT confirmed yet — see the open question below before wiring this up for real.
  # def handle_event("confirm_schedule", _params, socket) do
  #   send(self(), {:schedule_selected, %{date: socket.assigns.selected_date, slot_id: socket.assigns.selected_slot}})
  #   {:noreply, socket}
  # end

  def handle_event("confirm_schedule", _params, socket) do
    send_update(UdoWeb.HeaderComponent,
      id: "global-header",
      show_schedule_modal: false,
      scheduled_date: socket.assigns.selected_date,
      scheduled_slot_id: socket.assigns.selected_slot
    )

    {:noreply, socket}
  end


  defp auto_select_first_date(socket) do
    case socket.assigns.available_dates do
      [first_date | _] ->
        assign(socket, :selected_date, Date.to_string(first_date))

      _ ->
        assign(socket, :selected_date, nil)
    end
  end



end
