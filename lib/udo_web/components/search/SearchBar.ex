defmodule UdoWeb.SearchBar do
  @moduledoc """
  Header search box. Same search as the iOS search screen (Udo.Search):
  brand autocomplete while typing and, for signed-in users, recent searches
  and recently visited stores when the box is empty. History is shared with iOS.
  """
  use UdoWeb, :live_component

  alias Udo.Brands.BrandSearch
  alias Udo.Search

  @brand_limit 6
  @recent_brand_limit 5

  @impl true
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:current_user_id, fn -> nil end)
     |> assign_new(:query, fn -> "" end)
     |> assign_new(:brands, fn -> [] end)
     |> assign_new(:recent_searches, fn -> [] end)
     |> assign_new(:recent_brands, fn -> [] end)
     |> assign_new(:open, fn -> false end)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="relative flex-1" phx-click-away="close_results" phx-target={@myself}>
      <form role="search" phx-change="search" phx-submit="submit" phx-target={@myself}>
        <span class="absolute inset-y-0 left-0 flex items-center pl-3 pointer-events-none opacity-50">
          <.icon name="hero-magnifying-glass" class="size-4" />
        </span>
        <input type="text" name="q" value={@query} phx-debounce="300"
          phx-focus="focus" phx-target={@myself}
          maxlength={Search.max_query_length()}
          placeholder="Search foods, drinks & more..." autocomplete="off"
          class="w-full pl-9 pr-4 py-2 text-sm bg-gray-100 border border-transparent rounded-full focus:outline-none focus:border-orange-400 focus:bg-white transition" />
      </form>

      <div :if={@open and (@brands != [] or @recent_searches != [] or @recent_brands != [])}
        class="absolute top-full left-0 right-0 mt-2 bg-white rounded-xl shadow-lg border border-gray-100 max-h-96 overflow-y-auto z-50">
        <div :if={@recent_searches != []}>
          <.heading>Recent searches</.heading>
          <button :for={s <- @recent_searches} type="button" phx-click="select_query" phx-value-query={s.query} phx-target={@myself}
            class="w-full text-left px-4 py-2 hover:bg-orange-50 flex items-center gap-3 cursor-pointer">
            <.icon name="hero-clock" class="size-4 text-gray-400 flex-shrink-0" />
            <span class="text-sm text-gray-700 truncate">{s.query}</span>
          </button>
        </div>

        <div :if={@recent_brands != []}>
          <.heading>Recently visited</.heading>
          <.brand_row :for={%{brand: b} <- @recent_brands} brand={b} target={@myself} />
        </div>

        <div :if={@brands != []}>
          <.heading>Stores</.heading>
          <.brand_row :for={b <- @brands} brand={b} target={@myself} />
        </div>

        <button :if={@query == "" and (@recent_searches != [] or @recent_brands != [])}
          type="button" phx-click="clear_history" phx-target={@myself}
          class="w-full px-4 py-2 text-xs font-medium text-orange-500 hover:bg-orange-50 border-t border-gray-100 cursor-pointer">
          Clear search history
        </button>
      </div>
    </div>
    """
  end

  defp heading(assigns) do
    ~H"""
    <div class="px-4 pt-3 pb-1 text-xs font-semibold uppercase tracking-wide text-gray-400">
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp brand_row(assigns) do
    ~H"""
    <button type="button" phx-click="select_brand" phx-value-id={@brand.id} phx-value-type={@brand.brand_type} phx-target={@target}
      class="w-full text-left px-4 py-3 hover:bg-orange-50 flex items-center gap-3 cursor-pointer border-b border-gray-50 last:border-0">
      <span class="w-8 h-8 rounded-lg bg-gray-100 flex-shrink-0 flex items-center justify-center overflow-hidden">
        <img :if={@brand.logo_url not in [nil, ""]} src={@brand.logo_url} alt={@brand.name} class="w-full h-full object-cover" />
        <span :if={@brand.logo_url in [nil, ""]} class="text-base">🍽️</span>
      </span>
      <span class="text-sm text-gray-800 truncate">{@brand.name}</span>
    </button>
    """
  end

  @impl true
  def handle_event("search", %{"q" => value}, socket) do
    {:noreply, run_search(socket, value)}
  end

  def handle_event("focus", _params, socket) do
    {:noreply, run_search(socket, socket.assigns.query)}
  end

  # Enter: open the best match, or just remember the search when nothing matches.
  def handle_event("submit", %{"q" => value}, socket) do
    q = Search.clean_query(value)

    case BrandSearch.search(q, 1) do
      [top | _] ->
        {:noreply, go_to_brand(socket, q, top.id, top.brand_type)}

      [] ->
        record(socket, q, nil)
        {:noreply, run_search(socket, value)}
    end
  end

  def handle_event("select_brand", %{"id" => id} = params, socket) do
    {:noreply, go_to_brand(socket, Search.clean_query(socket.assigns.query), id, params["type"])}
  end

  def handle_event("select_query", %{"query" => query}, socket) do
    {:noreply, run_search(socket, query)}
  end

  def handle_event("clear_history", _params, socket) do
    if user_id = socket.assigns.current_user_id, do: Search.clear_history(user_id, :all)
    {:noreply, run_search(socket, "")}
  end

  def handle_event("close_results", _params, socket) do
    {:noreply, assign(socket, open: false)}
  end

  # A typed query shows matching brands plus matching past searches (iOS
  # include=brands,history); an empty one shows the user's history.
  defp run_search(socket, value) do
    q = Search.clean_query(value)
    user_id = socket.assigns.current_user_id

    {brands, searches, visited} =
      cond do
        q != "" ->
          searches = if user_id, do: Search.list_recent_searches(user_id, q), else: []
          {BrandSearch.search(q, @brand_limit), searches, []}

        user_id ->
          visited = user_id |> Search.list_recent_brands() |> Enum.take(@recent_brand_limit)
          {[], Search.list_recent_searches(user_id), visited}

        true ->
          {[], [], []}
      end

    assign(socket,
      query: value,
      brands: brands,
      recent_searches: searches,
      recent_brands: visited,
      open: true
    )
  end

  defp go_to_brand(socket, q, brand_id, brand_type) do
    record(socket, q, brand_id)

    socket
    |> assign(query: "", brands: [], recent_searches: [], recent_brands: [], open: false)
    |> push_navigate(to: UdoWeb.StorePath.path(brand_id, brand_type))
  end

  # Best effort: history must never block search or navigation. A query too
  # short to search is dropped so it can't fail the brand visit with it.
  defp record(%{assigns: %{current_user_id: nil}}, _q, _brand_id), do: :ok

  defp record(socket, q, brand_id) do
    query = if BrandSearch.terms(q) != [], do: q
    Search.record_history(socket.assigns.current_user_id, query, brand_id)
    :ok
  end
end
