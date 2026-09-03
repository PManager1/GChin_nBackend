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

  defp fetch_schedule_data(socket) do
    dates = Udo.AvailabilityAPI.list_available_dates()

    slots_by_date =
      Enum.into(dates, %{}, fn date ->
        {Date.to_string(date), Udo.AvailabilityAPI.get_slots_for_date(date)}
      end)

    assign(socket,
      available_dates: dates,
      slots_by_date: slots_by_date,
      schedule_status: :loaded,
      selected_date: nil,
      selected_slot: nil
    )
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
              <p class="text-sm font-bold text-gray-900 mb-2">Choose a date</p>
              <div class="flex gap-2 overflow-x-auto pb-2 mb-4">
                <button :for={date <- @available_dates} type="button"
                    phx-click="select_date" phx-value-date={Date.to_string(date)} phx-target={@myself}
                    class={[
                      "flex-shrink-0 px-4 py-2 rounded-xl text-sm font-semibold transition",
                      @selected_date == Date.to_string(date) && "bg-orange-500 text-white" || "bg-gray-100 text-gray-800 hover:bg-gray-200"
                    ]}>
                    {Calendar.strftime(date, "%a %b %-d")}
                  </button>
              </div>

              <div :if={@selected_date}>
                <p class="text-sm font-bold text-black-900 mb-2">Choose a time</p>
                <div class="space-y-2">
                  <button :for={slot <- Map.get(@slots_by_date, @selected_date, [])} type="button"
                    phx-click="select_slot" phx-value-slot-id={slot.slot_id} phx-target={@myself}
                    class={[
                      "w-full flex items-center justify-between px-4 py-3.5 rounded-2xl border transition text-left",
                      @selected_slot == slot.slot_id && "border-orange-500 bg-orange-50/50 text-black-900 font-semibold" || "border-gray-200 text-gray-800 hover:border-gray-300 bg-white"
                    ]}>
                    <span class="text-sm font-medium">{slot.start_time} – {slot.end_time}</span>
                    <span class={["w-5 h-5 rounded-full border flex items-center justify-center",
                      @selected_slot == slot.slot_id && "border-orange-500 bg-orange-500" || "border-gray-300 bg-white"
                    ]}>
                      <span :if={@selected_slot == slot.slot_id} class="w-2 h-2 rounded-full bg-white"></span>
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
              Confirm Schedule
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

  @impl true
  def handle_event("open_schedule_modal", _params, socket) do
    {:noreply, assign(socket, show_schedule_modal: true)}
  end

  # @impl true
  #   def handle_event("open_schedule", _, socket) do
  #     {:noreply, assign(socket, show_schedule_modal: true)}
  #   end

  @impl true
  def handle_event("close_schedule_modal", _params, socket) do
    {:noreply, assign(socket, show_schedule_modal: false)}
  end
# SCHEDULE MODAL END

  @impl true
  def handle_event("close", _params, socket) do
    send(self(), {:schedule_modal_closed})
    {:noreply, socket}
  end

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
