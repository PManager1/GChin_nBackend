defmodule UdoWeb.ClaimStoreLive do
  use UdoWeb, :live_view

  alias Udo.Geocoding

  # /claimstore — restaurant owners claim their business. Design copied from testPages/ClaimPage.html
  # (same way as ContactLive). One of two doors into the same claim (the other is /owner): the
  # claim is saved by Udo.Leads.claim_restaurant/1 (which texts Jay), then the owner goes to
  # /merchant?claim=TOKEN to log in, pick their code and accept the merchant terms.
  # Business address: Google suggestions from the server (Udo.Geocoding), like the address popup.
  # ?ref=CODE prefills the referral code (from a QR or link).
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #claim-page.
  # /merchant-terms (live action :terms) shows the terms text from UdoWeb.MerchantTerms.

  alias UdoWeb.MerchantTerms

  @roles ["Owner", "Manager"]
  @empty %{
    "name" => "",
    "phone" => "",
    "email" => "",
    "business" => "",
    "address" => "",
    "ref" => "",
    "website" => ""
  }

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, %{assigns: %{live_action: :terms}} = socket) do
    {:ok,
     assign(socket,
       page_title: "Merchant terms",
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: :simple
     ), layout: {UdoWeb.Layouts, :app}}
  end

  def mount(params, _session, socket) do
    ref = params["ref"] |> to_string() |> String.trim() |> String.upcase() |> String.slice(0, 30)

    {:ok,
     assign(socket,
       page_title: "Claim your business",
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: :simple,
       roles: @roles,
       role: hd(@roles),
       error: nil,
       ip: UdoWeb.ContactLive.visitor_ip(socket),
       form: to_form(%{@empty | "ref" => ref}, as: :claim),
       # Business address suggestions: Google Places through Udo.Geocoding (server key only).
       # One session token covers the typing and the pick, so Google bills them as one.
       places_session: Ecto.UUID.generate(),
       addr_suggestions: [],
       place: nil
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("pick_role", %{"role" => role}, socket) when role in @roles do
    {:noreply, assign(socket, role: role)}
  end

  # Any typing: keep the values. Typing in the address box asks Google for suggestions
  # (3+ letters) and drops an earlier pick, so it can't belong to a different address.
  def handle_event("change", %{"claim" => params} = all, socket) do
    socket =
      assign(socket,
        form: to_form(Map.new(@empty, fn {k, v} -> {k, params[k] || v} end), as: :claim)
      )

    if all["_target"] == ["claim", "address"] do
      q = String.trim(params["address"] || "")

      suggestions =
        if String.length(q) < 3,
          do: [],
          else: Geocoding.autocomplete(q, socket.assigns.places_session)

      {:noreply, assign(socket, addr_suggestions: suggestions, place: nil)}
    else
      {:noreply, socket}
    end
  end

  # Picked a suggestion: Google's full address goes in the box, its map point is kept for the lead.
  def handle_event("addr_pick", %{"place_id" => place_id, "label" => label}, socket) do
    result = Geocoding.place_details(place_id, socket.assigns.places_session)
    # A details call ends the Places billing session; the next search starts a new one.
    socket = assign(socket, places_session: Ecto.UUID.generate(), addr_suggestions: [])

    {address, place} =
      case result do
        {:ok, p} -> {p.formatted || label, Map.put(p, :place_id, place_id)}
        {:error, _} -> {label, nil}
      end

    params = Map.put(socket.assigns.form.params, "address", address)
    {:noreply, assign(socket, form: to_form(params, as: :claim), place: place)}
  end

  def handle_event("addr_close", _params, socket) do
    {:noreply, assign(socket, addr_suggestions: [])}
  end

  def handle_event("send", %{"claim" => params}, socket) do
    params = Map.new(@empty, fn {k, _} -> {k, String.trim(params[k] || "")} end)
    params = %{params | "ref" => params["ref"] |> String.upcase() |> String.slice(0, 30)}
    socket = assign(socket, form: to_form(params, as: :claim))

    case problem(params) do
      nil ->
        # Honeypot: people can't see this field, bots fill it. Act sent, save nothing.
        if params["website"] != "" do
          {:noreply, push_navigate(socket, to: ~p"/merchant")}
        else
          case save_lead(Map.put(params, "role", socket.assigns.role), socket.assigns) do
            {:ok, lead} ->
              {:noreply, push_navigate(socket, to: ~p"/merchant?#{[claim: Udo.Leads.claim_token(lead)]}")}

            {:error, :invalid, message} ->
              {:noreply, assign(socket, error: message)}

            {:error, :limited} ->
              {:noreply,
               assign(socket, error: "Too many messages. Please try again in a few minutes.")}

            {:error, _} ->
              {:noreply, assign(socket, error: "Couldn't send right now. Please try again soon.")}
          end
        end

      msg ->
        {:noreply, assign(socket, error: msg)}
    end
  end

  defp problem(p) do
    cond do
      p["name"] == "" ->
        "Add your name."

      String.length(String.replace(p["phone"], ~r/\D/, "")) < 10 ->
        "Add a phone number with area code."

      !(p["email"] =~ ~r/^\S+@\S+\.\S+$/) ->
        "Add a valid email address."

      p["business"] == "" ->
        "Add the business name."

      p["address"] == "" ->
        "Add the business address."

      true ->
        nil
    end
  end

  # Header progress bar: the claim form is near the end of setup (log in and code come next).
  @progress 75

  defp save_lead(p, assigns) do
    Udo.Leads.claim_restaurant(%{
      name: p["name"],
      phone: p["phone"],
      email: p["email"],
      restaurant: p["business"],
      address: p["address"],
      role: p["role"],
      ref: p["ref"],
      place: assigns.place,
      page: "/claimstore",
      ip: assigns.ip
    })
  end

  @impl true
  def render(%{live_action: :terms} = assigns) do
    assigns = assign(assigns, version: MerchantTerms.version(), updated: MerchantTerms.updated())

    ~H"""
    <.page_style />
    <div id="claim-page">
      <div class="px-4 sm:px-6">
        <header class="max-w-3xl mx-auto py-6">
          <.link navigate={~p"/"} class="font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo
            first_class="text-o-accentink"
            rest_class=""
          /></.link>
        </header>
        <main id="terms-page" class="max-w-3xl mx-auto py-10 sm:py-16">
          <h1 class="font-o-display font-extrabold text-4xl sm:text-5xl tracking-tight">
            Merchant terms
          </h1>
          <p class="mt-3 text-sm text-o-muted">Version {@version} · Last updated {@updated}</p>
          <div class="mt-8 rounded-3xl bg-o-surface border border-o-line p-6 sm:p-10">
            <MerchantTerms.terms />
          </div>
          <p class="mt-8 text-sm">
            <.link navigate={~p"/claimstore"} class="font-semibold text-o-accent underline">
              Back to claim your business
            </.link>
          </p>
        </main>
      </div>
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, progress: @progress)

    ~H"""
    <.page_style />

    <div id="claim-page">
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto py-6 flex items-center justify-between gap-4">
          <.link
            navigate={~p"/"}
            class="cursor-pointer font-o-display font-extrabold text-2xl tracking-tight"
          ><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
          <%!-- Setup progress (top right). Logging in and picking a code come next, on /merchant. --%>
          <div
            id="claim-progress"
            role="progressbar"
            aria-label="Setup progress"
            aria-valuemin="0"
            aria-valuemax="100"
            aria-valuenow={@progress}
            class="w-36 sm:w-52"
            style={"--pct: #{@progress}%"}
          >
            <div class="flex items-baseline justify-between text-xs">
              <span class="font-semibold text-o-muted tracking-wide uppercase">
                Almost there
              </span>
              <span class="font-o-display font-bold text-sm text-o-ink tabular-nums">
                {@progress}%
              </span>
            </div>
            <div class="progress-track mt-2 h-1.5 rounded-full bg-o-tint overflow-hidden">
              <div class="progress-fill h-full rounded-full"></div>
            </div>
          </div>
        </header>

        <main
          id="top"
          class="max-w-5xl mx-auto grid lg:grid-cols-[1fr_1.1fr] gap-12 lg:gap-20 items-start py-10 sm:py-16"
        >
          <!-- Left -->
          <section class="min-w-0 lg:sticky lg:top-10">
            <h1 class="font-o-display font-extrabold text-5xl sm:text-6xl leading-[1.02] tracking-tight">
              Claim your<br />restaurant.
            </h1>
            <p class="mt-5 text-lg text-o-muted max-w-sm">
              Tell us who you are. We confirm by phone before you get access to menus and orders.
            </p>

            <ol class="mt-10 grid gap-6 max-w-sm">
              <li
                :for={
                  {title, text, n} <- [
                    {"Send your claim", "Your details and the business you own or manage.", 1},
                    {"We call to confirm",
                     "A short call to the restaurant's public number, usually within a business day.",
                     2},
                    {"You get access", "Manage your menu, orders and payouts.", 3}
                  ]
                }
                class="flex gap-4"
              >
                <span class="font-o-display font-bold text-o-accent w-5 shrink-0">{n}</span>
                <div>
                  <div class="font-semibold">{title}</div>
                  <div class="text-o-muted text-sm mt-0.5">{text}</div>
                </div>
              </li>
            </ol>
            <p class="mt-10 text-sm text-o-muted max-w-sm">0% commission for founding restaurants. Customers pay the $1. No monthly fees.</p>
          </section>

          <!-- Right: form -->
          <section
            class="min-w-0 rounded-3xl bg-o-surface border border-o-line p-6 sm:p-10"
            style="box-shadow: 0 30px 60px -40px var(--shadow)"
          >
            <.form
              for={@form}
              id="claim-form"
              phx-change="change"
              phx-submit="send"
              class="grid gap-7"
              novalidate
            >
              <div>
                <div id="roleLabel" class="text-sm font-semibold">I am the</div>
                <div
                  role="radiogroup"
                  aria-labelledby="roleLabel"
                  id="roles"
                  class="flex flex-wrap gap-2 mt-3"
                >
                  <button
                    :for={r <- @roles}
                    type="button"
                    role="radio"
                    aria-checked={to_string(r == @role)}
                    phx-click="pick_role"
                    phx-value-role={r}
                    class="pill rounded-full border border-o-line px-4 py-2 text-sm font-medium transition-colors"
                  >{r}</button>
                </div>
              </div>
              <div>
                <label for="fName" class="text-sm font-semibold">Your name</label>
                <input
                  id="fName"
                  name={@form[:name].name}
                  value={@form[:name].value}
                  class="field"
                  autocomplete="name"
                  maxlength="100"
                  placeholder="Full name"
                />
              </div>
              <div class="grid sm:grid-cols-2 gap-7">
                <div>
                  <label for="fPhone" class="text-sm font-semibold">Phone</label>
                  <input
                    id="fPhone"
                    type="tel"
                    name={@form[:phone].name}
                    value={@form[:phone].value}
                    data-phone
                    phx-hook="PhoneMask"
                    class="field"
                    autocomplete="tel"
                    maxlength="30"
                    placeholder="202-555-0100"
                  />
                </div>
                <div>
                  <label for="fEmail" class="text-sm font-semibold">Email</label>
                  <input
                    id="fEmail"
                    type="email"
                    name={@form[:email].name}
                    value={@form[:email].value}
                    class="field"
                    autocomplete="email"
                    maxlength="200"
                    placeholder="you@restaurant.com"
                  />
                </div>
              </div>
              <div>
                <label for="fBiz" class="text-sm font-semibold">Business name</label>
                <input
                  id="fBiz"
                  name={@form[:business].name}
                  value={@form[:business].value}
                  class="field"
                  maxlength="150"
                  placeholder="As customers know it"
                />
              </div>
              <div class="relative">
                <label for="fAddr" class="text-sm font-semibold">Business address</label>
                <input
                  id="fAddr"
                  name={@form[:address].name}
                  value={@form[:address].value}
                  class="field"
                  autocomplete="off"
                  phx-debounce="300"
                  maxlength="250"
                  placeholder="Start typing the street address"
                  role="combobox"
                  aria-autocomplete="list"
                  aria-controls="addr-suggest"
                  aria-expanded={to_string(@addr_suggestions != [])}
                />
                <%!-- Google suggestions (Udo.Geocoding.autocomplete/2). Picking one is optional. --%>
                <div
                  :if={@addr_suggestions != []}
                  id="addr-suggest"
                  role="listbox"
                  phx-click-away="addr_close"
                  class="absolute z-20 mt-1 w-full overflow-hidden rounded-xl border border-o-line bg-o-surface shadow-lg"
                >
                  <button
                    :for={s <- @addr_suggestions}
                    type="button"
                    role="option"
                    phx-click="addr_pick"
                    phx-value-place_id={s.place_id}
                    phx-value-label={s.description}
                    class="block w-full px-4 py-2.5 text-left text-sm text-o-ink hover:bg-o-tint focus:bg-o-tint cursor-pointer"
                  >
                    {s.description}
                  </button>
                </div>
              </div>
              <div>
                <label for="fRef" class="text-sm font-semibold">
                  Referral code <span class="font-normal text-o-muted">(optional)</span>
                </label>
                <input
                  id="fRef"
                  name={@form[:ref].name}
                  value={@form[:ref].value}
                  class="field uppercase"
                  maxlength="30"
                  autocomplete="off"
                  placeholder="Who sent you?"
                />
              </div>
              <p class="text-sm text-o-muted">
                Next you'll confirm your phone, pick your referral code and accept the
                <a href={~p"/merchant-terms"} target="_blank" class="font-semibold text-o-accent underline">merchant terms</a>.
              </p>
              <%!-- Honeypot: hidden from people, bots fill it in. --%>
              <div class="hidden" aria-hidden="true">
                <label for="fWebsite">Website</label>
                <input
                  id="fWebsite"
                  name={@form[:website].name}
                  value={@form[:website].value}
                  tabindex="-1"
                  autocomplete="off"
                />
              </div>
              <p :if={@error} id="formErr" class="text-sm text-o-hot -mt-3" role="alert">{@error}</p>
              <button
                type="submit"
                phx-disable-with="Sending…"
                class="justify-self-start rounded-full bg-o-accent text-o-accentfg font-semibold px-7 py-3.5"
              >
                Continue
              </button>
            </.form>

          </section>
        </main>
      </div>

    </div>
    """
  end

  # Fonts and the "o-" color vars (light + dark), shared by the claim form and the terms page.
  defp page_style(assigns) do
    ~H"""
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link
      rel="stylesheet"
      href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600;700&display=swap"
    />
    <style>
      #claim-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --tint: #E3EEE6;
        --shadow: rgba(21,33,27,.12);
      }
      [data-theme="dark"] #claim-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --tint: #1F3328;
        --shadow: rgba(0,0,0,.45); color-scheme: dark;
      }
      #claim-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #claim-page h1 { text-wrap: balance; }
      #claim-page .field { width: 100%; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; padding: .7rem 0; color: var(--ink); border-radius: 0; box-shadow: none; }
      #claim-page .field::placeholder { color: var(--muted); opacity: .7; }
      #claim-page .field:focus { outline: none; border-bottom-color: var(--accent); }
      #claim-page .pill[aria-checked="true"] { background: var(--ink); color: var(--bg); border-color: var(--ink); }
      #claim-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @keyframes claim-rise { from { transform: translateY(8px); opacity: 0 } to { transform: none; opacity: 1 } }
      #claim-page .rise { animation: claim-rise .4s cubic-bezier(.2,.8,.2,1); }
      #claim-page .progress-track { box-shadow: inset 0 0 0 1px var(--line); }
      #claim-page .progress-fill {
        width: var(--pct); position: relative;
        background: linear-gradient(90deg, color-mix(in srgb, var(--accent) 70%, var(--bg)), var(--accent));
        box-shadow: 0 0 10px -2px var(--accent);
        transition: width .8s cubic-bezier(.2,.8,.2,1);
        animation: claim-fill 1.1s cubic-bezier(.2,.8,.2,1);
      }
      #claim-page .progress-fill::after {
        content: ""; position: absolute; inset: 0; border-radius: inherit;
        background: linear-gradient(90deg, transparent, rgba(255,255,255,.45), transparent);
        background-size: 200% 100%; animation: claim-shine 2.4s ease-in-out infinite;
      }
      @keyframes claim-fill { from { width: 0 } }
      @keyframes claim-shine { from { background-position: 200% 0 } to { background-position: -200% 0 } }
      @media (prefers-reduced-motion: reduce) {
        #claim-page .rise, #claim-page .progress-fill, #claim-page .progress-fill::after { animation: none; transition: none; }
      }
    </style>
    """
  end

end
