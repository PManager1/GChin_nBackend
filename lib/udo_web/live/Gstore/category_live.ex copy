defmodule UdoWeb.GStore.CategoryLive do
  use UdoWeb, :live_view
  use UdoWeb.GStoreCartHandlers
  import UdoWeb.CategoryRibbon
  import UdoWeb.ItemCard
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
        _ -> %{}
      end

    {:ok,
     assign(socket, brand: brand, brand_id: brand_id, quantities: quantities, cart_count: 0, selected_item: nil),
     layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_params(%{"slug" => slug} = params, _uri, socket) do
    category = CategoryConfig.get_category_by_key(slug)
    subcategory = params["subcategory"]

    items =
      if category do
        Udo.Products.list_items_by_category(socket.assigns.brand_id, CategoryConfig.category_key(category), subcategory)
      else
        []
      end

    {:noreply, assign(socket, category: category, subcategory: subcategory, items: items)}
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

      <h1 class="text-3xl font-bold text-gray-900 mb-4">{@category.label}</h1>

      <.category_ribbon brand_id={@brand_id} active_slug={CategoryConfig.slugify(@category.label)} />

      <div class="flex flex-wrap gap-2 my-4">
        <.link
          patch={~p"/gstore/#{@brand_id}/category/#{CategoryConfig.category_key(@category)}"}
          class={[
            "px-4 py-2 rounded-full text-sm font-medium",
            is_nil(@subcategory) && "bg-orange-500 text-white" || "bg-gray-100 text-gray-700 hover:bg-gray-200"
          ]}
        >
          All
        </.link>
        <.link
          :for={sub <- @category.subcategories}
          patch={~p"/gstore/#{@brand_id}/category/#{CategoryConfig.category_key(@category)}?subcategory=#{sub}"}
          class={[
            "px-4 py-2 rounded-full text-sm font-medium",
            @subcategory == sub && "bg-orange-500 text-white" || "bg-gray-100 text-gray-700 hover:bg-gray-200"
          ]}
        >
          {sub}
        </.link>
      </div>

      <div :if={@items == []} class="py-16 text-center text-gray-400">
        No items found for "{@category.label}"<span :if={@subcategory}> / {@subcategory}</span>.
      </div>



      <div class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 gap-x-4 gap-y-10 mt-6">
        <.item_card :for={item <- @items} item={item} brand_id={@brand_id} quantities={@quantities} />
      </div>

      <.live_component module={UdoWeb.GItemModal} id="item-modal" item={@selected_item} recommended={Enum.take(@items, 8)} />
    </div>

    <div :if={!@category}>
      <.page_header title="Category not found" />
    </div>
    """
  end
end



# on line 56
# <.page_header title="Category not found" />


# removed from line 39  -  after - <h1 class="text-3xl font-bold text-gray-900 mb-4">{@category.label}</h1>

      # <.category_ribbon brand_id={@brand_id} active_slug={CategoryConfig.slugify(@category.label)} />
