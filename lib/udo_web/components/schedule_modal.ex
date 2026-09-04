defmodule UdoWeb.ScheduleModal do
  use UdoWeb, :live_component

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if just_opened?(socket) do
        fetch_schedule_data(socket)
      else
        socket
        |> assign_new(:available_dates, fn -> [] end)
        |> assign_new(:slots_by_date, fn -> %{} end)
        |> assign_new(:schedule_status, fn -> :idle end)
        |> assign_new(:selected_date, fn -> nil end)
        |> assign_new(:selected_slot, fn -> nil end)
      end

    {:ok, socket}
  end

  defp just_opened?(socket) do
    Map.get(socket.assigns, :open, false) == true and
      Map.get(socket.assigns, :schedule_status, :idle) == :idle
  end

  # defp fetch_schedule_data(socket) do
  #   dates = Udo.AvailabilityAPI.list_available_dates()

  #   slots_by_date =
  #     Enum.into(dates, %{}, fn date ->
  #       {Date.to_string(date), Udo.AvailabilityAPI.get_slots_for_date(date)}
  #     end)

  #   assign(socket,
  #     available_dates: dates,
  #     slots_by_date: slots_by_date,
  #     schedule_status: :loaded,
  #     selected_date: nil,
  #     selected_slot: nil
  #   )
  # end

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

    assign(socket,
      available_dates: dates,
      slots_by_date: slots_by_date,
      schedule_status: :loaded,
      selected_date: nil,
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



  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <div :if={@open} class="fixed inset-0 z-[100] flex items-center justify-center p-4"
           phx-window-keydown="close" phx-key="escape" phx-target={@myself}>
        <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>

        <div class="relative w-full max-w-lg bg-white rounded-3xl shadow-2xl overflow-hidden">
          <div class="flex items-center justify-between px-6 py-4 border-b border-gray-100">
            <h3 class="text-xl font-extrabold text-black">Schedule Delivery</h3>
            <button phx-click="close" phx-target={@myself}
              class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
              </svg>
            </button>
          </div>

          <div class="px-6 py-6">
            <p :if={@schedule_status == :loading} class="text-sm text-gray-500 text-center py-8">
              Loading available times…
            </p>

            <p :if={@schedule_status == :loaded and @available_dates == []} class="text-sm text-gray-500 text-center py-8">
              No delivery windows available right now.
            </p>

            <div :if={@schedule_status == :loaded and @available_dates != []}>
              <p class="text-sm font-bold text-black-900 mb-2">Choose a date</p>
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

              <p :if={is_nil(@selected_date)} class="text-sm font-semibold text-red-600 mb-2">
                Please select a date to continue
              </p>

              <div :if={@selected_date}>
                <p class={["text-sm font-bold mb-2", is_nil(@selected_slot) && "text-red-600" || "text-black-900"]}>
                  {if is_nil(@selected_slot), do: "Please select a time to continue", else: "Choose a time"}
                </p>


                <div class="space-y-2">
                  <button :for={slot <- Map.get(@slots_by_date, @selected_date, [])} type="button"
                    phx-click="select_slot" phx-value-slot-id={slot.slot_id} phx-target={@myself}
                    class={[
                      "w-full flex items-center justify-between px-4 py-3.5 rounded-2xl border transition text-left cursor-pointer",
                      @selected_slot == slot.slot_id && "border-orange-500 bg-orange-50/50 text-gray-900 font-semibold" || "border-gray-200 text-gray-800 hover:border-gray-300 bg-white"
                    ]}>
                    <span class="text-sm font-semibold">{slot.start_time} – {slot.end_time}</span>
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

          <div class="px-6 py-4 border-t border-gray-100 bg-white">
            <button type="button" phx-click="confirm_schedule" phx-target={@myself}
              disabled={is_nil(@selected_date) or is_nil(@selected_slot)}
              class="w-full h-12 rounded-xl bg-[#B7410E] hover:bg-[#9A360B] text-white font-semibold text-sm transition disabled:opacity-40 disabled:cursor-not-allowed">
              Confirm
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end



# SCHEDULE MODAL START

  # @impl true
  # def handle_event("open_schedule", _params, socket) do
  #   {:noreply, assign(socket, show_schedule_modal: true)}
  # end

  # @impl true
  # def handle_event("open_schedule_modal", _params, socket) do
  #   {:noreply, assign(socket, show_schedule_modal: true)}
  # end

  # @impl true
  #   def handle_event("open_schedule", _, socket) do
  #     {:noreply, assign(socket, show_schedule_modal: true)}
  #   end

  # @impl true
  # def handle_event("close_schedule_modal", _params, socket) do
  #   {:noreply, assign(socket, show_schedule_modal: false)}
  # end

  # def handle_event("close", _params, socket) do
  #   send_update(UdoWeb.HeaderComponent, id: "global-header", schedule_open: false)
  #   {:noreply, socket}
  # end


  # @impl true
  # def handle_event("close", _params, socket) do
  #   send(self(), {:schedule_modal_closed})
  #   {:noreply, socket}
  # end

  def handle_event("select_date", %{"date" => date}, socket) do
    {:noreply, assign(socket, selected_date: date, selected_slot: nil)}
  end

  def handle_event("select_slot", %{"slot-id" => slot_id}, socket) do
    {:noreply, assign(socket, selected_slot: slot_id)}
  end

  # NOT confirmed yet — see the open question below before wiring this up for real.
  def handle_event("confirm_schedule", _params, socket) do
    send(self(), {:schedule_selected, %{date: socket.assigns.selected_date, slot_id: socket.assigns.selected_slot}})
    {:noreply, socket}
  end



end
