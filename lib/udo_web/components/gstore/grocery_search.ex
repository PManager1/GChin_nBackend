defmodule UdoWeb.GrocerySearch do
  @moduledoc """
  Store search bar + overlay for /gstore/:id (port of GrocerySearchOverlay.svelte).

  Usage in a LiveView:

      socket = UdoWeb.GrocerySearch.attach(socket, aisles)

  and in the template:

      <.store_search ... />

  Events are handled by a lifecycle hook (attach_hook), so they never collide
  with handle_event clauses injected by `use UdoWeb.GStoreCartHandlers`.
  """
  use Phoenix.Component
  import Phoenix.LiveView, only: [attach_hook: 4]

  @suggestion_limit 8

  # ---------------------------------------------------------------------------
  # Setup
  # ---------------------------------------------------------------------------

  def attach(socket, aisles) do
    index =
      for aisle <- aisles || [], item <- aisle.items || [], item do
        %{
          item: item,
          name: to_string(get(item, :name) || ""),
          name_down: String.downcase(to_string(get(item, :name) || "")),
          category_down: String.downcase(to_string(aisle.category || ""))
        }
      end

    socket
    |> assign(
      search_index: index,
      search_query: "",
      search_term: "",
      search_open: false,
      search_results: []
    )
    |> attach_hook(:grocery_search, :handle_event, &handle_search_event/3)
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  defp handle_search_event("search_open", _params, socket),
    do: {:halt, assign(socket, search_open: true)}

  defp handle_search_event("search_close", _params, socket),
    do: {:halt, assign(socket, search_open: false)}

  defp handle_search_event("search_change", %{"q" => q}, socket),
    do: {:halt, assign(socket, search_query: q, search_open: true)}

  defp handle_search_event("search_submit", %{"q" => q}, socket),
    do: {:halt, commit(socket, q)}

  defp handle_search_event("search_select", %{"term" => term}, socket),
    do: {:halt, commit(socket, term)}

  defp handle_search_event("search_clear", _params, socket),
    do: {:halt, assign(socket, search_query: "", search_term: "", search_results: [], search_open: false)}

  defp handle_search_event(_event, _params, socket), do: {:cont, socket}

  defp commit(socket, term) do
    term = String.trim(term || "")
    q = String.downcase(term)

    results =
      if q == "" do
        []
      else
        socket.assigns.search_index
        |> Enum.filter(&(String.contains?(&1.name_down, q) or String.contains?(&1.category_down, q)))
        |> Enum.map(& &1.item)
      end

    assign(socket, search_query: term, search_term: term, search_results: results, search_open: false)
  end

  # ---------------------------------------------------------------------------
  # Component: input + overlay
  # ---------------------------------------------------------------------------

  attr :store_name, :string, default: ""
  attr :query, :string, default: ""
  attr :open, :boolean, default: false
  attr :index, :list, default: []
  attr :aisles, :list, default: []
  attr :class, :string, default: ""

  def store_search(assigns) do
    ~H"""
    <div
      class={["relative w-full md:w-[420px]", @class]}
      phx-click-away="search_close"
      phx-window-keydown={@open && "search_close"}
      phx-key="Escape"
    >
      <form phx-change="search_change" phx-submit="search_submit" role="search">
        <label class="flex items-center gap-2 px-4 h-12 rounded-full bg-white border-2 border-gray-200 focus-within:border-orange-300 focus-within:ring-4 focus-within:ring-orange-100 transition">
          <svg class="w-5 h-5 text-gray-500 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M21 21l-4.35-4.35M17 10.5a6.5 6.5 0 11-13 0 6.5 6.5 0 0113 0z" />
          </svg>
          <input
            type="text"
            name="q"
            value={@query}
            placeholder={"Search #{@store_name}..."}
            autocomplete="off"
            phx-debounce="150"
            phx-focus="search_open"
            class="flex-1 bg-transparent border-0 p-0 text-base text-gray-900 placeholder:text-gray-400 focus:ring-0 focus:outline-none"
          />
          <button
            :if={@query != ""}
            type="button"
            phx-click="search_clear"
            class="cursor-pointer text-gray-400 hover:text-gray-600"
            aria-label="Clear search"
          >
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
            </svg>
          </button>
        </label>
      </form>

      <.overlay :if={@open} store_name={@store_name} query={@query} index={@index} aisles={@aisles} />
    </div>
    """
  end

  attr :store_name, :string
  attr :query, :string
  attr :index, :list
  attr :aisles, :list

  defp overlay(assigns) do
    q = String.trim(assigns.query || "")
    assigns = assign(assigns, q: q, state_b: q != "")

    assigns =
      if assigns.state_b do
        assign(assigns, suggestions: suggestions(assigns.index, q))
      else
        assign(assigns,
          topics: suggested_topics(assigns.aisles, assigns.index),
          popular: assigns.index |> Enum.map(& &1.item) |> Enum.filter(&available?/1) |> Enum.take(6),
          categories: categories(assigns.aisles)
        )
      end

    ~H"""
    <div
      class="absolute left-0 right-0 top-full mt-2 bg-white rounded-2xl shadow-2xl border border-gray-100 overflow-hidden z-50 max-h-[min(70vh,560px)] flex flex-col"
      role="dialog"
      aria-label="Search suggestions"
    >
      <div class="overflow-y-auto overscroll-contain">
        <%= if @state_b do %>
          <%!-- State B: live suggestions --%>
          <div :if={@suggestions == []} class="px-5 py-6 text-sm text-gray-500 text-center">
            No suggestions for "<span class="font-medium text-gray-700">{@q}</span>"
          </div>
          <ul :if={@suggestions != []} class="divide-y divide-gray-50">
            <li :for={it <- @suggestions}>
              <button
                type="button"
                phx-click="search_select"
                phx-value-term={get(it, :name)}
                class="cursor-pointer w-full flex items-center gap-3 px-4 py-2.5 hover:bg-orange-50/50 transition text-left"
              >
                <.thumb item={it} size="w-9 h-9" />
                <span class="flex-1 text-sm text-gray-800 font-medium">
                  <%= case highlight(to_string(get(it, :name) || ""), @q) do %>
                    <% {pre, match, post} -> %>{pre}<span class="font-bold text-gray-900">{match}</span>{post}
                    <% name -> %>{name}
                  <% end %>
                </span>
                <svg class="w-4 h-4 text-gray-400 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                  <path stroke-linecap="round" stroke-linejoin="round" d="M21 21l-4.35-4.35M17 10.5a6.5 6.5 0 11-13 0 6.5 6.5 0 0113 0z" />
                </svg>
              </button>
            </li>
          </ul>
        <% else %>
          <%!-- State A: topics / popular / categories --%>
          <div :if={@topics != []} class="px-4 pt-4">
            <p class="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5">Suggested topics</p>
            <div class="flex flex-wrap gap-2">
              <button
                :for={topic <- @topics}
                type="button"
                phx-click="search_select"
                phx-value-term={topic}
                class="cursor-pointer px-3 py-1.5 rounded-full bg-gray-100 hover:bg-orange-50 hover:text-orange-700 hover:border-orange-200 border border-transparent text-sm text-gray-700 font-medium transition"
              >
                {topic}
              </button>
            </div>
          </div>

          <div :if={@popular != []} class="px-4 pt-5">
            <p class="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5">Popular in {@store_name}</p>
            <div class="grid grid-cols-2 gap-2.5">
              <button
                :for={it <- @popular}
                type="button"
                phx-click="search_select"
                phx-value-term={get(it, :name)}
                class="cursor-pointer flex items-center gap-2.5 bg-gray-50 hover:bg-orange-50 rounded-xl px-3 py-2 text-left transition"
              >
                <.thumb item={it} size="w-10 h-10" bg="bg-white border border-gray-100" />
                <span class="text-sm text-gray-800 font-medium leading-snug line-clamp-2">{get(it, :name)}</span>
              </button>
            </div>
          </div>

          <div :if={@categories != []} class="px-4 pt-5 pb-5">
            <p class="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5">Categories &amp; essentials</p>
            <div class="space-y-4">
              <div :for={cat <- @categories}>
                <p class="text-sm font-bold text-gray-900 mb-2">{cat.name}</p>
                <div class="grid grid-cols-2 gap-2.5">
                  <button
                    :for={it <- cat.items}
                    type="button"
                    phx-click="search_select"
                    phx-value-term={get(it, :name)}
                    class="cursor-pointer flex items-center gap-2 rounded-xl px-1.5 py-1 text-left hover:bg-orange-50 transition"
                  >
                    <.thumb item={it} size="w-9 h-9" />
                    <span class="text-sm text-gray-700 font-medium leading-snug line-clamp-2">{get(it, :name)}</span>
                  </button>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  attr :item, :any, required: true
  attr :size, :string, default: "w-9 h-9"
  attr :bg, :string, default: "bg-gray-100"

  defp thumb(assigns) do
    assigns = assign(assigns, src: thumb_url(assigns.item), name: get(assigns.item, :name))

    ~H"""
    <div class={[@size, @bg, "rounded-lg flex items-center justify-center overflow-hidden flex-shrink-0"]}>
      <img :if={@src} src={@src} alt={@name} class="max-h-full max-w-full object-contain" loading="lazy" />
      <span :if={!@src} class="text-base text-gray-300">🥟</span>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp suggestions(index, q) do
    qd = String.downcase(q)

    index
    |> Enum.filter(&String.contains?(&1.name_down, qd))
    # names that start with the query first
    |> Enum.sort_by(&if(String.starts_with?(&1.name_down, qd), do: 0, else: 1))
    |> Enum.take(@suggestion_limit)
    |> Enum.map(& &1.item)
  end

  defp suggested_topics(aisles, index) do
    cats = aisles |> Enum.map(& &1.category) |> Enum.reject(&(&1 in [nil, ""]))

    words =
      index
      |> Enum.map(&(&1.name_down |> String.split(" ", trim: true) |> List.first()))
      |> Enum.filter(&(is_binary(&1) and String.length(&1) > 2))
      |> Enum.frequencies()
      |> Enum.sort_by(fn {_w, n} -> -n end)
      |> Enum.take(4)
      |> Enum.map(fn {w, _} -> String.capitalize(w) end)

    (cats ++ words) |> Enum.uniq() |> Enum.take(8)
  end


  defp categories(aisles) do
  aisles
  |> Enum.map(fn aisle ->
    %{
      name: aisle.category,
      items: (aisle.items || []) |> Enum.filter(&available?/1) |> Enum.take(4)
    }
  end)
  |> Enum.filter(&(&1.name not in [nil, ""] and &1.items != []))
end


  defp highlight(name, q) do
    case :binary.match(String.downcase(name), String.downcase(q)) do
      {idx, len} ->
        {binary_part(name, 0, idx), binary_part(name, idx, len),
         binary_part(name, idx + len, byte_size(name) - idx - len)}

      :nomatch ->
        name
    end
  end

  defp available?(item), do: get(item, :available) != false

  @doc "Same image priority as the old Svelte thumb(): size 400 → last image → raw_image_url."
  def thumb_url(item) do
    images =
      case get(item, :images) do
        list when is_list(list) -> list
        _ -> []
      end

    sized = Enum.find(images, &(to_string(get(&1, :size)) == "400"))

    cond do
      sized -> get(sized, :url)
      images != [] -> get(List.last(images), :url)
      true -> get(item, :raw_image_url) || get(item, :image_url)
    end
  end

  # Works for structs, atom-keyed maps and string-keyed (JSON) maps.
  defp get(m, key) when is_map(m), do: Map.get(m, key) || Map.get(m, Atom.to_string(key))
  defp get(_, _), do: nil
end
