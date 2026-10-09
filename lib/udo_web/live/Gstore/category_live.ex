defmodule UdoWeb.GStore.CategoryLive do
  use UdoWeb, :live_view
  use UdoWeb.GStoreCartHandlers
  import UdoWeb.CategoryRibbon
  import UdoWeb.ItemCard
  import UdoWeb.GrocerySearch, only: [store_search: 1]
  alias UdoWeb.CategoryConfig

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(%{"brand_id" => brand_id}, _session, socket) do
    brand =
      case Udo.BrandSearchAPI.get_brand(brand_id) do
        {:ok, data} -> data
        {:error, _} -> nil
      end

    quantities =
      case socket.assigns[:current_user] do
        %{id: uid} ->
          case Udo.Carts.get_cart(uid, brand_id) do
            nil -> %{}
            cart -> Map.new(cart.items, &{&1.product_key, &1.quantity})
          end

        _ ->
          %{}
      end

    # The search bar searches the whole store, not just this category.
    # Only load the full catalog once the socket is connected, so the
    # initial (dead) HTTP render doesn't run the query twice.
    store_aisles =
      if connected?(socket), do: Udo.Products.list_store_items_by_aisle(brand_id), else: []

    socket =
      socket
      |> assign(
        brand: brand,
        brand_id: brand_id,
        quantities: quantities,
        cart_count: 0,
        selected_item: nil,
        item_modal_brand_id: brand_id,
        store_aisles: store_aisles
      )
      |> UdoWeb.GrocerySearch.attach(store_aisles)

    {:ok, socket, layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_params(%{"slug" => slug} = params, _uri, socket) do
    category = CategoryConfig.get_category_by_key(slug)
    subcategory = params["subcategory"]

    items =
      if category do
        Udo.Products.list_items_by_category(
          socket.assigns.brand_id,
          CategoryConfig.category_key(category),
          CategoryConfig.subcategory_terms(category, subcategory)
        )
      else
        []
      end

    {:noreply,
     socket
     |> assign(category: category, subcategory: subcategory, items: items)
     # Picking a subcategory / category exits any active search
     |> assign(search_query: "", search_term: "", search_results: [], search_open: false)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div :if={@category}>
      <div class="text-sm text-gray-500 mb-2">
        <.link navigate={~p"/gstore/#{@brand_id}"} class="text-orange-600 hover:underline">Store Home</.link>
        <span class="mx-1">/</span>
        <span>{@category.label}</span>
      </div>

      <div class="flex flex-col md:flex-row md:items-center md:justify-between gap-4 mb-4">
        <h1 class="text-2xl sm:text-3xl font-bold text-gray-900 break-words">{@category.label}</h1>

        <.store_search
          :if={@brand}
          store_name={@brand["name"]}
          query={@search_query}
          open={@search_open}
          index={@search_index}
          aisles={@store_aisles}
        />
      </div>

      <.category_ribbon brand_id={@brand_id} active_slug={CategoryConfig.slugify(@category.label)} />

      <%!-- Search results (store-wide) --%>
      <div :if={@search_term != ""} class="mt-6">
        <div class="flex flex-wrap items-center justify-between gap-2 mb-3">
          <h2 class="min-w-0 break-words text-xl font-bold text-gray-900">
            Results for "{@search_term}"
            <span class="ml-1 text-base font-medium text-gray-400">({length(@search_results)})</span>
          </h2>
          <button
            type="button"
            phx-click="search_clear"
            class="cursor-pointer text-sm font-semibold text-orange-600 hover:text-orange-700"
          >
            Back to {@category.label}
          </button>
        </div>

        <div :if={@search_results == []} class="py-16 text-center text-gray-400">
          Nothing in {@brand && @brand["name"]} matches "{@search_term}".
        </div>

        <div class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 gap-x-4 gap-y-10 mt-6">
          <.item_card :for={{item, i} <- Enum.with_index(@search_results)} dom_id={"s#{i}"} item={item} brand_id={@brand_id} quantities={@quantities} class="w-full" />
        </div>
      </div>

      <%!-- Normal category view --%>
      <div :if={@search_term == ""}>
        <div :if={@category.subcategories != []} class="flex flex-wrap gap-2 my-4">
          <.link
            patch={~p"/gstore/#{@brand_id}/category/#{CategoryConfig.url_key(@category)}"}
            class={[
              "px-4 py-2 rounded-full text-sm font-medium",
              (is_nil(@subcategory) && "bg-orange-500 text-white") || "bg-gray-100 text-gray-700 hover:bg-gray-200"
            ]}
          >
            All
          </.link>
          <.link
            :for={label <- Enum.map(@category.subcategories, &CategoryConfig.sub_label/1)}
            patch={~p"/gstore/#{@brand_id}/category/#{CategoryConfig.url_key(@category)}?subcategory=#{label}"}
            class={[
              "px-4 py-2 rounded-full text-sm font-medium",
              (@subcategory == label && "bg-orange-500 text-white") || "bg-gray-100 text-gray-700 hover:bg-gray-200"
            ]}
          >
            {label}
          </.link>
        </div>

        <div :if={@items == []} class="py-16 text-center text-gray-400">
          No items found for "{@category.label}"<span :if={@subcategory}> / {@subcategory}</span>.
        </div>

        <div class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 gap-x-4 gap-y-10 mt-6">
          <.item_card :for={{item, i} <- Enum.with_index(@items)} dom_id={"c#{i}"} item={item} brand_id={@brand_id} quantities={@quantities} class="w-full" />
        </div>
      </div>

      <.live_component
        module={UdoWeb.GItemModal}
        id="item-modal"
        item={@selected_item}
        recommended={Enum.take(@items, 8)}
      />
    </div>

    <div :if={!@category}>
      <.page_header title="Category not found" />
    </div>
    """
  end
end
