defmodule UdoWeb.AdminSiteVariablesLive do
  use UdoWeb, :live_view

  # /admin/site-variables — site-wide values (Udo.SiteVariables), opened from the
  # "Site Variables" card on /admin. One row per part of the site.

  alias Udo.SiteVariables

  on_mount {UdoWeb.AdminLive, :require_admin}

  # {title, about, [{key, label, input type, placeholder}]}
  @rows [
    {"All Pages", "Shown on every page: header, browser tab title, Google results.",
     [{"company_name", "Company Name", "text", "U-DO"}]},
    {"Home Page", "Fields for the home page are coming soon (tagline, headline, ...).", []},
    {"Contact Us", "Shown on the /contact page. Leave a box empty to hide it.",
     [
       {"contact_phone", "Phone Number", "tel", "(555) 123-4567"},
       {"contact_email", "Email Address", "email", "help@example.com"}
     ]}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Site Variables · Admin",
       rows: @rows,
       form: form_values(SiteVariables.get()),
       errors: %{}
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  @impl true
  def handle_event("save", %{"v" => params}, socket) do
    case SiteVariables.update(params) do
      {:ok, values} ->
        {:noreply,
         socket
         |> assign(form: form_values(values), errors: %{})
         |> put_flash(:info, "Site variables saved.")}

      {:error, errors} when is_map(errors) ->
        {:noreply,
         socket
         |> assign(form: Map.merge(socket.assigns.form, params), errors: errors)
         |> put_flash(:error, "Fix the boxes in red. Nothing was saved.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Couldn't save. Please try again.")}
    end
  end

  defp form_values(values), do: Map.new(values, fn {key, value} -> {key, value || ""} end)

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl mx-auto">
      <div class="flex items-center gap-3 mb-1">
        <.link navigate={~p"/admin"} class="text-gray-400 hover:text-gray-600 transition">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
          </svg>
        </.link>
        <h1 class="text-2xl font-bold text-gray-900">🌐 Site Variables</h1>
      </div>
      <p class="text-sm text-gray-500 mb-6">
        Site-wide info. Changes show on the live site within about a minute.
      </p>

      <form id="site-variables-form" phx-submit="save" class="space-y-6">
        <div
          :for={{title, about, fields} <- @rows}
          id={"row-" <> slug(title)}
          class="rounded-2xl border border-gray-200 bg-white p-5"
        >
          <h2 class="font-semibold text-gray-900">{title}</h2>
          <p class="text-sm text-gray-500 mb-4">{about}</p>
          <div :if={fields != []} class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <label
              :for={{key, label, type, placeholder} <- fields}
              class="block text-xs text-gray-600"
            >
              {label}
              <input
                type={type}
                name={"v[#{key}]"}
                value={@form[key]}
                placeholder={placeholder}
                class={[
                  "mt-1 w-full rounded-lg border bg-white px-3 py-2 text-sm text-gray-900",
                  @errors[key] && "border-red-400",
                  !@errors[key] && "border-gray-200"
                ]}
              />
              <span :if={@errors[key]} class="block mt-1 text-xs text-red-600">{@errors[key]}</span>
            </label>
          </div>
        </div>

        <button
          type="submit"
          class="px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600"
        >
          Save site variables
        </button>
      </form>
    </div>
    """
  end

  defp slug(title), do: title |> String.downcase() |> String.replace(" ", "-")
end
