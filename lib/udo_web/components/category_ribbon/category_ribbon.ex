defmodule UdoWeb.CategoryRibbon do
  use UdoWeb, :html # 👈 This imports
  use Phoenix.Component
  alias UdoWeb.CategoryConfig

  attr :brand_id, :string, required: true
  attr :active_slug, :string, default: nil

  def category_ribbon(assigns) do
    categories = CategoryConfig.categories()
    # active = assigns.active_slug || CategoryConfig.slugify(hd(categories).label)
    active = assigns.active_slug || CategoryConfig.category_key(hd(categories))

    assigns = assign(assigns, categories: categories, active: active)

    ~H"""
    <div class="relative border-b border-gray-100 bg-white">
      <div id="category-ribbon-scroll" class="flex gap-6 overflow-x-auto px-4 py-4 sm:px-6 [scrollbar-width:none] [-ms-overflow-style:none] [&::-webkit-scrollbar]:hidden">
        <.link
          :for={c <- @categories}
          navigate={~p"/gstore/#{@brand_id}/category/#{CategoryConfig.category_key(c)}"}
          class="flex flex-shrink-0 flex-col items-center gap-2 w-24"
        >
          <div class={[
            "w-16 h-16 flex items-center justify-center overflow-hidden",
            c.rounded && "rounded-full" || "rounded-lg",
            active?(c, @active) && "ring-2 ring-orange-500 bg-orange-50" || "bg-gray-50"
          ]}>
            <img src={c.img} alt={c.label} class={["w-full h-full", c.fit || "object-cover"]} />
          </div>
          <span class={[
            "text-sm font-semibold text-center leading-tight",
            active?(c, @active) && "text-orange-600 underline" || "text-gray-900"
          ]}>
            {c.label}
          </span>
        </.link>
      </div>

      <button type="button"
        onclick="document.getElementById('category-ribbon-scroll').scrollBy({left: 300, behavior: 'smooth'})"
        class="absolute right-2 top-1/2 -translate-y-1/2 w-9 h-9 rounded-full bg-white shadow-md border border-gray-200 hidden sm:flex items-center justify-center text-gray-600 hover:bg-gray-50 cursor-pointer">
        <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" />
        </svg>
      </button>
    </div>
    """
  end

  defp active?(c, active) when is_binary(active) do
  a = String.downcase(active)
  a == String.downcase(CategoryConfig.category_key(c)) or a == CategoryConfig.slugify(c.label)
end

  defp active?(_c, _active), do: false

end
