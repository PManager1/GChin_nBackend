defmodule UdoWeb.DriverInviteLive do
  use UdoWeb, :live_view

  # /drive?ref=CODE: where a driver card's QR lands (via /d/CODE, which counts the scan).
  # The driver leaves a name and phone (Udo.Leads.driver_ref/1, with texts consent), then gets
  # the pros app store buttons. Saving the phone here is what keeps the restaurant's code on
  # iPhone: the App Store passes nothing to the app. The driver is linked to the restaurant
  # when they become a driver (Udo.Referrals.attach_driver_ref/1).
  # The brand is fixed to BigShift, like the printed card it comes from.
  # Page colors use "o-" prefixed Tailwind names (see app.css), same system as /owner.

  alias Udo.Leads

  @brand "BigShift"

  @impl true
  def mount(params, _session, socket) do
    code = params["ref"] |> to_string() |> String.trim() |> String.upcase() |> String.slice(0, 30)
    versions = Udo.AppVersion.get()

    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: true,
       brand: @brand,
       code: code,
       restaurant: Udo.Referrals.restaurant_for_code(code),
       ios_url: versions["ip_store_url"],
       android_url: versions["ap_store_url"],
       form: to_form(%{"name" => "", "phone" => ""}, as: :driver),
       error: nil,
       saved: false,
       ip: UdoWeb.ContactLive.visitor_ip(socket)
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("save", %{"driver" => params}, socket) do
    attrs = %{name: params["name"], phone: params["phone"], code: socket.assigns.code, ip: socket.assigns.ip}

    case Leads.driver_ref(attrs) do
      {:ok, _lead} ->
        {:noreply, assign(socket, saved: true, error: nil)}

      {:error, :invalid, message} ->
        {:noreply, assign(socket, error: message, form: to_form(params, as: :driver))}

      {:error, :limited} ->
        {:noreply, assign(socket, error: "Too many tries. Please wait a few minutes.", form: to_form(params, as: :driver))}

      {:error, _} ->
        {:noreply, assign(socket, error: "Something went wrong. Please try again.", form: to_form(params, as: :driver))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link
      rel="stylesheet"
      href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600;700&family=JetBrains+Mono:wght@400;600&display=swap"
    />
    <style>
      #drive-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6;
      }
      [data-theme="dark"] #drive-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328; color-scheme: dark;
      }
      #drive-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; min-height: 100vh; }
      #drive-page h1 { text-wrap: balance; }
      #drive-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
    </style>

    <div id="drive-page">
      <div class="px-4 sm:px-6">
        <header class="max-w-xl mx-auto py-5">
          <span class="font-o-display font-extrabold text-2xl tracking-tight"><span class="text-o-accentink">Big</span>Shift</span>
        </header>

        <main class="max-w-xl mx-auto pb-16">
          <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Drive with {@brand}</p>
          <h1 id="invite-h" class="font-o-display font-extrabold text-4xl sm:text-5xl leading-[1.05] tracking-tight">
            <%= if @restaurant do %>
              {@restaurant} invited you to drive with {@brand}
            <% else %>
              You're invited to drive with {@brand}
            <% end %>
          </h1>
          <p class="mt-4 text-lg text-o-muted">You keep 100% of the delivery fee and tips. Leave your number and get the app.</p>

          <div class="mt-8 rounded-2xl border border-o-line bg-o-surface p-6">
            <.form :if={!@saved} for={@form} id="driver-form" phx-submit="save" class="grid gap-4">
              <div>
                <label for="driver-name" class="text-sm font-semibold">First name</label>
                <input id="driver-name" name={@form[:name].name} value={@form[:name].value} required maxlength="60" autocomplete="given-name"
                  class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
              </div>
              <div>
                <label for="driver-phone" class="text-sm font-semibold">Mobile number</label>
                <input id="driver-phone" name={@form[:phone].name} value={@form[:phone].value} type="tel" required autocomplete="tel" placeholder="(202) 555-0147"
                  class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
              </div>
              <p :if={@error} id="driver-error" class="text-sm text-o-hot">{@error}</p>
              <button class="rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Continue</button>
              <p id="driver-consent" class="text-xs text-o-muted">
                By continuing you agree to get texts from {@brand} about driving. Msg &amp; data rates may apply. Reply STOP to opt out.
                <.link href={~p"/legal/privacy-policy"} class="underline underline-offset-2 hover:text-o-ink">Privacy</.link>
              </p>
            </.form>

            <div :if={@saved} id="driver-saved" class="flex flex-col gap-4">
              <div class="font-o-display font-bold text-2xl">You're in. Now get the app.</div>
              <p class="text-o-muted">Sign up in the app with the same mobile number, so {@restaurant || "your restaurant"} gets credit for inviting you.</p>
              <div class="flex flex-wrap gap-3">
                <a :if={@ios_url} id="ios-store" href={@ios_url} class="rounded-full bg-o-ink text-o-bg px-5 py-3 font-semibold">App Store</a>
                <a :if={@android_url} id="android-store" href={@android_url} class="rounded-full bg-o-ink text-o-bg px-5 py-3 font-semibold">Google Play</a>
              </div>
              <p :if={!@ios_url and !@android_url} class="text-sm text-o-muted">The app links are coming soon. We'll text you.</p>
            </div>
          </div>
        </main>
      </div>
    </div>
    """
  end
end
