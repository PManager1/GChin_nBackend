defmodule UdoWeb.SearchBar do
  use UdoWeb, :live_component

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:query, fn -> "" end)
     |> assign_new(:results, fn -> [] end)
     |> assign_new(:results_open, fn -> false end)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="relative flex-1" phx-click-away="close_results" phx-target={@myself}>
      <span class="absolute inset-y-0 left-0 flex items-center pl-3 pointer-events-none opacity-50">
        <.icon name="hero-magnifying-glass" class="size-4" />
      </span>
      <input type="text" value={@query} phx-keyup="search" phx-debounce="300" phx-target={@myself}
        placeholder="Search stores, or items..." autocomplete="off"
        class="w-full pl-9 pr-4 py-2 text-sm bg-gray-100 border border-transparent rounded-full focus:outline-none focus:border-orange-400 focus:bg-white transition" />

      <div :if={@results_open and @results != []}
        class="absolute top-full left-0 right-0 mt-2 bg-white rounded-xl shadow-lg border border-gray-100 max-h-80 overflow-y-auto z-50">
        <button :for={r <- @results} type="button" phx-click="select_result" phx-value-id={r.id} phx-target={@myself}
          class="w-full text-left px-4 py-3 hover:bg-orange-50 flex items-center gap-3 cursor-pointer border-b border-gray-50 last:border-0">
          <svg class="w-4 h-4 text-gray-400 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
          </svg>
          <span class="text-sm text-gray-900">{r.name}</span>
        </button>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("search", %{"value" => value}, socket) do
    results = if String.length(value) >= 2, do: mock_results(value), else: []
    {:noreply, assign(socket, query: value, results: results, results_open: results != [])}
  end

  def handle_event("close_results", _params, socket) do
    {:noreply, assign(socket, results_open: false)}
  end

  def handle_event("select_result", %{"id" => id}, socket) do
    # TODO backend hookup: push_navigate to the real store/result page
    send(self(), {:search_result_selected, id})
    {:noreply, assign(socket, query: "", results: [], results_open: false)}
  end

  # Placeholder until Udo.SearchAPI is wired up.
  defp mock_results(query) do
    [
      %{id: "1", name: "#{query} Pizza Place"},
      %{id: "2", name: "#{query} Grocery"},
      %{id: "3", name: "#{query} Market"}
    ]
  end
end
