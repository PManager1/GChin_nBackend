defmodule UdoWeb.ContactLive do
  use UdoWeb, :live_view

  # /contact — phone and email from Udo.SiteVariables (set on /admin/site-variables).
  # They load after the page shows (assign_async): grey placeholders until then.
  # An empty value, or a failed load, hides that line.

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Contact us", cart_count: 0, current_address: nil)
     |> assign_async(:contact, fn -> {:ok, %{contact: Udo.SiteVariables.contact()}} end),
     layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 py-12">
      <h1 class="text-2xl sm:text-3xl font-bold text-black">Contact us</h1>
      <p class="mt-2 text-gray-600">
        Questions about an order or {Udo.SiteVariables.company_name()}? Reach us here.
      </p>

      <div id="contact-info" class="mt-6 space-y-3 text-gray-900">
        <.async_result :let={%{"contact_phone" => phone, "contact_email" => email}} assign={@contact}>
          <:loading>
            <div id="contact-loading" class="space-y-3" aria-busy="true">
              <div class="h-5 w-48 rounded bg-gray-200 animate-pulse"></div>
              <div class="h-5 w-64 rounded bg-gray-200 animate-pulse"></div>
            </div>
          </:loading>
          <:failed></:failed>
          <p :if={phone}>
            📞 <a href={"tel:" <> tel(phone)} class="text-orange-600 hover:underline">{phone}</a>
          </p>
          <p :if={email}>
            ✉️ <a href={"mailto:" <> email} class="text-orange-600 hover:underline">{email}</a>
          </p>
        </.async_result>
      </div>
    </div>
    """
  end

  defp tel(phone), do: String.replace(phone, ~r/[^\d+]/, "")
end
