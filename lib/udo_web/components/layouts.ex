defmodule UdoWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use UdoWeb, :html

  embed_templates "layouts/*"

  @doc """
  Layout for the /a pages: same as `app.html.heex`, without the site header
  (address, cart, sign-in are for customers, not admin tools).
  """
  def admin(assigns) do
    ~H"""
    <main id="page">
      <div class="mx-auto px-4 py-4 sm:px-6 sm:py-8 lg:px-8">
        <.flash_group flash={@flash} id="app-flash-group" />
        {@inner_content}
      </div>
    </main>
    """
  end


  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  attr :show_connection_flash, :boolean,
    default: nil,
    doc: "show the reconnect pop-ups; nil = :show_connection_flash config (false in config/prod.exs)"

  def flash_group(assigns) do
    assigns =
      update(assigns, :show_connection_flash, fn
        nil -> Application.get_env(:udo, :show_connection_flash, true)
        show -> show
      end)

    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        :if={@show_connection_flash}
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        :if={@show_connection_flash}
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The site footer (from testPages/footer.html), on the public pages only: not on /a
  or on pages where people are busy with one thing (checkout, chat, account, store pages).
  Styles are the `bs-` classes in app.css. Links to pages that don't exist yet are
  commented out until those pages are built.

  A page picks its footer in its mount:
    * `show_footer: true` (or `:main`) → this footer. On /, /grocery, /about,
      /owner, /influencer, /contact, /journey, /how.
    * `show_footer: :simple` → the one-line `simple_footer/1`. On /claimstore.
    * not set → no footer.
  Plain controller pages call it themselves under their content: /legal, /blog and the
  priv/pages files (UdoWeb.PageController.static_page/2).
  New page? Add it to one of the lists in test/udo_web/live/owner_live_test.exs
  (the test fails until you do), and here if it gets a footer.

  `show_header: false` hides the site header (pages with their own header bar):
  /owner, /influencer, /contact, /journey, /claimstore, /how.
  """
  def footer(assigns) do
    assigns =
      assign(assigns,
        company: Udo.SiteVariables.company_name(),
        email: Udo.SiteVariables.contact()["contact_email"]
      )

    ~H"""
    <footer class="bs-footer" aria-labelledby="bs-footer-heading">
      <h2 id="bs-footer-heading" class="bs-sr">Site footer</h2>
      <div class="bs-wrap">
        <div class="bs-cta">
          <div>
            <p class="bs-cta-title">Own a restaurant? Keep more of every order.</p>
            <p class="bs-cta-sub">0% commission for the restaurants. Customers pay the $1 flat fee. <br/> No monthly fees.</p>
          </div>
          <div class="bs-cta-btns">
            <a href="/claimstore" class="bs-btn bs-btn-primary">Claim your restaurant</a>
            <%!-- <a href="/drive" class="bs-btn">Drive with {@company}</a> --%>
          </div>
        </div>

        <div class="bs-cols">
          <div class="bs-brand-col">
            <a href="/" class="bs-logo"><UdoWeb.HeaderComponent.logo first_class="bs-logo-first" rest_class="" /></a>
            <p class="bs-about">
              Fair local delivery for restaurants, drivers and customers. Starting in Washington, DC. Claim your restaurant anywhere in the US; we'll open your area as restaurants join.
            </p>
            <p class="bs-contact"><span :if={@email}>{@email}<br /></span>Washington, DC</p>
          </div>

          <nav aria-label="Order">
            <h3 class="bs-col-title">Order</h3>
            <ul class="bs-links">
              <%!-- <li><a href="/restaurants">Restaurants</a></li> --%>
              <li><a href="/grocery">Groceries</a></li>
              <%!-- <li><a href="/pickup">Pickup</a></li> --%>
              <%!-- <li><a href="/schedule">Schedule a delivery</a></li> --%>
              <%!-- <li><a href="/where-we-deliver">Where we deliver</a></li> --%>
            </ul>
          </nav>

          <nav aria-label="For restaurants">
            <h3 class="bs-col-title">For restaurants</h3>
            <ul class="bs-links">
              <li><a href="/claimstore">Claim your restaurant</a></li>
              <li><a href="/owner">Pricing</a></li>
              <%!-- <li><a href="/founding-restaurants">Founding restaurants</a></li> --%>
              <%!-- <li><a href="/refer/restaurant">Refer a restaurant</a></li> --%>
              <%!-- <li><a href="/merchant/sign-in">Merchant sign in</a></li> --%>
            </ul>
          </nav>

          <%!-- No driver pages yet: the whole column comes back when they exist.
          <nav aria-label="For drivers and shoppers">
            <h3 class="bs-col-title">Drivers and shoppers</h3>
            <ul class="bs-links">
              <li><a href="/drive">Drive with {@company}</a></li>
              <li><a href="/drive/pay">How pay works</a></li>
              <li><a href="/drive/tips">Keep 100% of tips</a></li>
              <li><a href="/refer/driver">Refer a driver</a></li>
              <li><a href="/driver/sign-in">Driver sign in</a></li>
            </ul>
          </nav>
          --%>

          <nav aria-label="Company">
            <h3 class="bs-col-title">Company</h3>
            <ul class="bs-links">
              <li><a href="/about">Why {@company} exists</a></li>
              <li><a href="/blog">Blog</a></li>
              <li><a href="/contact">Contact</a></li>
              <%!-- <li><a href="/help">Help center</a></li> --%>
              <%!-- <li><a href="/terms">Terms</a></li> --%>
              <li><a href="/legal/privacy-policy">Privacy</a></li>
            </ul>
          </nav>
        </div>

        <div class="bs-trust">
          <strong>Every receipt shows where the money goes.</strong>
          <span>Real store prices. Drivers keep 100% of tips.</span>
        </div>

        <div class="bs-bottom">
          <span>&copy; {Date.utc_today().year} {@company}. Washington, DC.</span>
          <div class="bs-bottom-links">
            <%!-- <a href="/terms">Terms</a> --%>
            <a href="#top" class="bs-top">
              Back to top
              <svg
                width="16"
                height="16"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2.2"
                stroke-linecap="round"
                stroke-linejoin="round"
                aria-hidden="true"
              ><path d="M12 19V5M6 11l6-6 6 6" /></svg>
            </a>
          </div>
        </div>
      </div>
    </footer>
    """
  end

  @doc """
  Header bar for plain controller pages (/blog and the priv/pages files). The site header is a
  live component, which needs LiveView, so these pages use this one: logo and the claim button,
  same look as the bar on /how, same width as /owner (max-w-6xl). Uses the "o-" page tokens (inside #plain-page in app.css).
  """
  def public_header(assigns) do
    ~H"""
    <header class="max-w-6xl mx-auto flex items-center justify-between py-6">
      <a href="/" class="font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo
          first_class="text-o-accentink"
          rest_class=""
        /></a>
      <nav class="flex items-center gap-5 text-sm">
        <a href="/blog" class="hidden sm:inline text-o-muted hover:text-o-ink">Blog</a>
        <a href="/claimstore" class="rounded-full bg-o-accent text-o-accentfg px-4 py-2 font-semibold">
          Claim your restaurant
        </a>
      </nav>
    </header>
    """
  end

  @doc """
  The small one-line footer (from the bottom of testPages/ClaimPage.html). A page picks it with
  `show_footer: :simple`. Styles are `.bs-footer-simple` in app.css.
  """
  def simple_footer(assigns) do
    ~H"""
    <footer class="bs-footer-simple">
      <div class="bs-simple-row">
        <span>Fair delivery for restaurants and drivers</span>
        <span>Washington, DC</span>
      </div>
    </footer>
    """
  end

  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
