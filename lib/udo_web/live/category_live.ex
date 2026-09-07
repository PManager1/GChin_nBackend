defmodule UdoWeb.GStore.CategoryLive do
  use UdoWeb, :live_view
  import UdoWeb.CategoryRibbon
  alias UdoWeb.CategoryConfig

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(%{"brand_id" => brand_id, "slug" => slug}, _session, socket) do
    brand =
      case Udo.BrandSearchAPI.get_brand(brand_id) do
        {:ok, data} -> data
        {:error, _} -> nil
      end

    category = CategoryConfig.get_category_by_slug(slug)

    {:ok,
     assign(socket,
       brand: brand,
       brand_id: brand_id,
       category: category,
       cart_count: 0
     ), layout: {UdoWeb.Layouts, :app}}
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
        <span :for={sub <- @category.subcategories}
          class="px-4 py-2 rounded-full bg-gray-100 text-sm font-medium text-gray-700">
          {sub}
        </span>
      </div>

      <!-- TODO: real product grid, filtered via @category.api_key against the
           AWS backend — endpoint shape not confirmed yet. Placeholder below. -->
      <div class="py-16 text-center text-gray-400">
        Products for "{@category.label}" load here once the category-filtered endpoint is wired up.
      </div>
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
