defmodule UdoWeb.ClaimStoreLive do
  use UdoWeb, :live_view

  alias Udo.Geocoding

  # /claimstore — restaurant owners claim their business. Design copied from testPages/ClaimPage.html
  # (same way as ContactLive). The claim is saved as a lead (source "store_claim", shown on /a/leads,
  # Udo.Leads.claim_store/1) and emailed to the Notify email from /a/sitesettings
  # (Udo.Mailer.notify_admin/4); Jay then calls the restaurant to confirm.
  # Business address: Google suggestions from the server (Udo.Geocoding), like the address popup.
  # ?ref=CODE prefills the referral code (from a QR or link).
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #claim-page.
  # Merchant terms: one text (merchant_terms/1) shown in a popup on the form and on /merchant-terms
  # (live action :terms). The lead saves which version was agreed to, and when.
  # Change the text → bump @terms_version and @terms_updated.
  # "draft" until a lawyer has checked the text; the checked text becomes "v1".
  # Company name and contact email come from /a/sitesettings. The @terms_* values below are still
  # open: while one is nil the text uses neutral wording instead of showing a blank.

  @roles ["Owner", "Manager"]
  @terms_version "draft"
  @terms_updated "October 14, 2026"
  @terms_legal_entity nil
  @terms_state nil
  @terms_address nil
  @terms_payout_schedule nil
  @terms_reserve_pct nil
  @empty %{
    "name" => "",
    "phone" => "",
    "email" => "",
    "business" => "",
    "address" => "",
    "ref" => "",
    "terms" => "false",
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
       sent: nil,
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
        # Honeypot: people can't see this field, bots fill it. Act sent, send nothing.
        if params["website"] != "" do
          {:noreply, sent(socket, params)}
        else
          claim = Map.put(params, "role", socket.assigns.role)
          # One time for the lead and the email, so both show the same moment.
          agreed_at = DateTime.utc_now() |> DateTime.truncate(:second)

          # The lead (/a/leads) is the record; the email is extra. Either one reaching us is enough.
          case save_lead(claim, agreed_at, socket.assigns) do
            {:error, :limited} ->
              {:noreply,
               assign(socket, error: "Too many messages. Please try again in a few minutes.")}

            saved ->
              email = send_claim_email(claim, agreed_at, socket.assigns.place, socket.assigns.ip)

              if match?({:ok, _}, saved) or email == :ok do
                {:noreply, sent(socket, params)}
              else
                {:noreply,
                 assign(socket, error: "Couldn't send right now. Please try again soon.")}
              end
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

      p["terms"] != "true" ->
        "Accept the merchant terms to continue."

      true ->
        nil
    end
  end

  defp sent(socket, %{"name" => name, "business" => biz, "email" => email}) do
    first = name |> String.split() |> hd()
    assign(socket, sent: %{first_name: first, business: biz, email: email}, error: nil)
  end

  # Header progress bar: the claim form is the last step, so it starts near the end.
  defp progress(nil), do: 90
  defp progress(_sent), do: 100

  defp save_lead(p, agreed_at, assigns) do
    Udo.Leads.claim_store(%{
      name: p["name"],
      phone: p["phone"],
      email: p["email"],
      business: p["business"],
      address: p["address"],
      role: p["role"],
      ref: p["ref"],
      terms_version: @terms_version,
      terms_agreed_at: agreed_at,
      place: assigns.place,
      ip: assigns.ip
    })
  end

  defp send_claim_email(p, agreed_at, place, ip) do
    Udo.Mailer.notify_admin(
      "Store claim: #{p["business"]} (#{p["role"]})",
      """
      I am the: #{p["role"]}
      Name: #{p["name"]}
      Phone: #{p["phone"]}
      Email: #{p["email"]}
      Business: #{p["business"]}
      Address: #{p["address"]}
      Map point: #{map_point(place)}
      Referral code: #{if p["ref"] == "", do: "-", else: p["ref"]}
      Agreed to merchant terms: yes (#{@terms_version}, #{Calendar.strftime(agreed_at, "%Y-%m-%d %H:%M UTC")})
      """,
      p["email"],
      ip
    )
  end

  # Only known when a Google suggestion was picked.
  defp map_point(%{lat: lat, lng: lng}), do: "#{lat}, #{lng}"
  defp map_point(_place), do: "- (typed, not picked from the list)"

  @impl true
  def render(%{live_action: :terms} = assigns) do
    assigns = assign(assigns, version: @terms_version, updated: @terms_updated)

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
            <.merchant_terms />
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
    assigns = assign(assigns, terms_version: @terms_version)

    ~H"""
    <.page_style />

    <div id="claim-page">
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto py-6 flex items-center justify-between gap-4">
          <.link
            navigate={~p"/"}
            class="cursor-pointer font-o-display font-extrabold text-2xl tracking-tight"
          ><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
          <%!-- Setup progress (top right). 90% while filling the form, 100% once sent. --%>
          <div
            id="claim-progress"
            role="progressbar"
            aria-label="Setup progress"
            aria-valuemin="0"
            aria-valuemax="100"
            aria-valuenow={progress(@sent)}
            class="w-36 sm:w-52"
            style={"--pct: #{progress(@sent)}%"}
          >
            <div class="flex items-baseline justify-between text-xs">
              <span class="font-semibold text-o-muted tracking-wide uppercase">
                {if @sent, do: "All set", else: "Almost there"}
              </span>
              <span class="font-o-display font-bold text-sm text-o-ink tabular-nums">
                {progress(@sent)}%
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
              :if={!@sent}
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
              <label class="flex items-start gap-3 text-sm">
                <input type="hidden" name={@form[:terms].name} value="false" />
                <input
                  id="fTerms"
                  type="checkbox"
                  name={@form[:terms].name}
                  value="true"
                  checked={@form[:terms].value == "true"}
                  class="mt-1 w-4 h-4"
                  style="accent-color: var(--accent)"
                />
                <span>
                  I agree to the
                  <button
                    type="button"
                    id="terms-open"
                    phx-click={
                      JS.show(to: "#terms-modal", display: "flex") |> JS.focus(to: "#terms-close")
                    }
                    class="font-semibold text-o-accent underline"
                  >merchant terms</button>
                  and confirm I'm authorized to act for this business.
                </span>
              </label>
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
                Send claim
              </button>
            </.form>

            <div :if={@sent} id="sent" class="rise py-6">
              <span class="w-12 h-12 rounded-full bg-o-accent text-o-accentfg grid place-items-center"><svg
                width="24"
                height="24"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2.6"
                stroke-linecap="round"
              ><path d="m5 12 4.5 4.5L19 7" /></svg></span>
              <h2 class="font-o-display font-bold text-3xl mt-5">
                Claim received, {@sent.first_name}.
              </h2>
              <p class="text-o-muted mt-2">
                We'll call <span class="text-o-ink font-semibold">{@sent.business}</span>
                to confirm you're the owner. You'll hear from us at <span class="text-o-ink font-semibold">{@sent.email}</span>.
              </p>
              <div class="mt-6 inline-flex items-center gap-2 rounded-full bg-o-tint px-4 py-2 text-sm font-semibold text-o-accent">
                Status: pending verification
              </div>
              <p class="text-sm text-o-muted mt-4">
                Until you're approved, you can't edit menus, prices or payout details.
              </p>
            </div>
          </section>
        </main>
      </div>

      <%!-- Merchant terms popup. Opens and closes in the browser (JS commands), so typed values stay. --%>
      <div
        id="terms-modal"
        class="hidden fixed inset-0 z-50 items-center justify-center bg-black/60"
        phx-window-keydown={JS.hide(to: "#terms-modal")}
        phx-key="Escape"
      >
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="terms-title"
          phx-click-away={JS.hide(to: "#terms-modal")}
          class="flex flex-col w-[calc(100%-2rem)] max-w-lg max-h-[85vh] rounded-3xl bg-o-surface border border-o-line text-o-ink"
          style="box-shadow: 0 30px 60px -20px var(--shadow)"
        >
          <div class="flex items-baseline justify-between gap-4 px-6 pt-6">
            <h2 id="terms-title" class="font-o-display font-bold text-2xl">Merchant terms</h2>
            <span class="text-xs text-o-muted">{@terms_version}</span>
          </div>
          <div class="overflow-y-auto px-6 py-4">
            <.merchant_terms />
          </div>
          <div class="flex items-center justify-between gap-4 border-t border-o-line px-6 py-4">
            <a
              href={~p"/merchant-terms"}
              target="_blank"
              class="text-sm font-semibold text-o-accent underline"
            >
              Open in a new tab
            </a>
            <button
              type="button"
              id="terms-close"
              phx-click={JS.hide(to: "#terms-modal")}
              class="rounded-full bg-o-accent text-o-accentfg font-semibold px-6 py-2.5"
            >
              Close
            </button>
          </div>
        </div>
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

  # The merchant terms text. The popup and /merchant-terms both render this, so they can't differ.
  defp merchant_terms(assigns) do
    assigns =
      assign(assigns,
        company: Udo.SiteVariables.company_name(),
        email: Udo.SiteVariables.contact()["contact_email"],
        entity: @terms_legal_entity,
        state: @terms_state,
        address: @terms_address,
        payout_schedule: @terms_payout_schedule,
        reserve_pct: @terms_reserve_pct
      )

    ~H"""
    <div class="grid gap-4 text-sm leading-relaxed [&_h3]:font-semibold [&_h3]:text-base [&_h3]:mt-2 [&_ul]:list-disc [&_ul]:pl-5 [&_ul]:grid [&_ul]:gap-2">
      <h3>1. About These Terms</h3>
      <p>
        These Merchant Terms of Service (the "Terms") form a binding agreement between you, the
        restaurant or store owner ("Merchant" or "you"), and {if @entity,
          do: "#{@entity}, doing business as #{@company}",
          else: @company} ("the Company", "we" or "us").
      </p>
      <p>
        You accept these Terms when you check the box on the store claim form or when you begin
        using our services, whichever happens first. If you accept on behalf of a business, you
        confirm that you are authorized to bind that business.
      </p>
      <div class="rounded-xl bg-o-tint px-4 py-3">
        <p class="font-semibold">Summary</p>
        <ul class="mt-2">
          <li>You pay 0% commission. Our fee will never exceed $1.00 per Order.</li>
          <li>Customers pay us a small service fee. We process all card payments.</li>
          <li>You pay the card processing fees on your Orders and any chargebacks.</li>
          <li>You are responsible for your food: quality, safety, allergens and Order accuracy.</li>
          <li>
            Customers who order through the Platform are our customers. We do not share their contact details.
          </li>
          <li>Either party may end this agreement at any time.</li>
        </ul>
        <p class="mt-2 text-xs text-o-muted">
          This summary is provided for convenience only. The full Terms below govern.
        </p>
      </div>

      <h3>2. Our Relationship</h3>
      <p>
        We provide a technology platform that allows customers to order from you and allows
        independent drivers to deliver those orders.
      </p>
      <ul>
        <li>
          <strong>Independent business.</strong> You operate your own business and set your own
          menu, prices and hours. We do not control how you prepare food or run your kitchen.
        </li>
        <li>
          <strong>No partnership.</strong> These Terms do not create a partnership, joint venture,
          employment or agency relationship. Neither party may enter into any agreement or make any
          commitment on behalf of the other.
        </li>
        <li>
          <strong>Independent drivers.</strong> Drivers who deliver your Orders are independent
          contractors. They are not your employees or ours.
        </li>
        <li>
          <strong>Definitions.</strong> "Order" means a customer order placed through our apps or
          website. "Platform" means our apps, websites and tools. "Customer" means a person who
          places an Order through the Platform.
        </li>
      </ul>

      <h3>3. Fees</h3>
      <p>
        You pay 0% commission on your food sales. Our platform fee to you will never exceed $1.00
        per Order.
      </p>
      <ul>
        <li>
          <strong>Your fee.</strong> Your current per-Order fee is shown in your account. It starts
          at $0.00 unless we agree otherwise in writing.
        </li>
        <li>
          <strong>Founding Merchants.</strong> If you hold a Founding seat, your fee remains at the
          rate locked for that seat for as long as you hold it (see Section 8).
        </li>
        <li>
          <strong>Customer fees.</strong> Customers pay us a service fee (currently $1.00 per
          Order) and may also pay delivery fees, tips and taxes. These amounts belong to us or to
          the driver, not to you.
        </li>
        <li>
          <strong>Fee changes.</strong> We will give you at least 30 days' notice before changing
          your fee. No change will exceed the $1.00 cap or affect a Founding seat's locked rate.
        </li>
        <li>
          <strong>Menu prices.</strong> You set your menu prices. We ask that they match your
          in-store prices.
        </li>
      </ul>

      <h3>4. Payments, Card Fees and Payouts</h3>
      <p>
        We collect all customer payments for Platform Orders on your behalf through our payment
        processor (currently Stripe). You may not take card payments for Platform Orders directly.
      </p>
      <ul>
        <li>
          <strong>Card processing fees.</strong> You pay the card processing fees on the full
          amount of each Order. These fees are deducted from your payout.
        </li>
        <li>
          <strong>Chargebacks.</strong> If a customer disputes a charge with their bank, you are
          responsible for the disputed amount and any related fee. We will send you the details and
          help you respond.
        </li>
        <li>
          <strong>Refunds.</strong> If an Order is incorrect, incomplete, late due to your delay or
          unsafe to eat, we may refund the customer and deduct the refund from your payout.
        </li>
        <li>
          <strong>Reserve.</strong> {if @reserve_pct,
            do: "We hold back #{@reserve_pct}% of each payout",
            else: "We may hold back a portion of each payout, as shown in your account,"} as a reserve to cover refunds and chargebacks. We release any reserve that is not needed
          after 90 days, or when this agreement ends.
        </li>
        <li>
          <strong>Payouts.</strong>
          We pay you your food sales, less card processing fees, refunds,
          chargebacks, your per-Order fee and any reserve, {@payout_schedule ||
            "on the schedule shown in your account"}.
          We may deduct any amount you owe us from future payouts.
        </li>
        <li>
          <strong>Taxes.</strong> You are responsible for your own income taxes. Sales tax on
          Orders is handled as required by the law where the Order takes place. Where the law
          requires us to collect it, we will; otherwise, you are responsible for it.
        </li>
      </ul>

      <h3>5. Your Food and Your Orders</h3>
      <p>
        Because you pay little or nothing to use the Platform, you are responsible for your food
        and for your part of each Order.
      </p>
      <ul>
        <li>
          <strong>Menu accuracy.</strong> Keep your menu, prices, photos, hours and item
          availability accurate, and mark items as unavailable promptly.
        </li>
        <li>
          <strong>Food safety.</strong> Comply with all food-safety and health laws, and maintain
          all licenses and permits your business requires.
        </li>
        <li>
          <strong>Allergens.</strong> List allergens and ingredients accurately where the law
          requires it or a customer requests it.
        </li>
        <li>
          <strong>Packaging.</strong> Pack food so it travels safely, and seal bags and containers
          so that any tampering is visible.
        </li>
        <li>
          <strong>Order accuracy.</strong> Have Orders ready on time and complete. If an Order is
          incorrect, incomplete, cold because it was waiting on you, or unsafe, you bear the cost of
          the refund or replacement.
        </li>
        <li>
          <strong>Restricted items.</strong> Alcohol, tobacco, cannabis and other age-restricted
          items may not be sold through the Platform without our prior written approval.
        </li>
      </ul>

      <h3>6. Drivers and Delivery</h3>
      <p>
        We assign drivers to Orders and set driver pay. Drivers are independent and are not
        employed by you or by us.
      </p>
      <ul>
        <li>
          <strong>Handoff.</strong> Release each Order only to the driver shown in the app. Once
          the driver collects the Order, the delivery is a matter between the driver, the customer
          and us.
        </li>
        <li>
          <strong>Driver concerns.</strong> Report any driver who is rude, unsafe or repeatedly
          causes problems. On your request, we will stop assigning that driver to your store.
        </li>
        <li>
          <strong>Our review.</strong> We investigate driver complaints independently and may warn
          or remove a driver after repeated issues. These decisions are ours alone.
        </li>
        <li>
          <strong>Fair treatment.</strong> Do not keep drivers waiting without reason, and do not
          ask them to perform tasks outside the delivery.
        </li>
      </ul>

      <h3>7. Customers and Customer Data</h3>
      <p>
        Customers who order through the Platform are customers of the Company. Their accounts and
        contact details belong to us.
      </p>
      <ul>
        <li>
          <strong>Information you receive.</strong> Only what you need to prepare the Order, such
          as the items, special instructions and a first name or order number.
        </li>
        <li>
          <strong>Information you do not receive.</strong> Customer phone numbers, email addresses
          or home addresses, unless required by law.
        </li>
        <li>
          <strong>No solicitation.</strong> You may not use Order information to contact, market
          to, or redirect Platform customers to another service.
        </li>
        <li>
          <strong>Your existing customers.</strong> Customers who order from you directly (in
          store, by phone or through your own website) remain your customers. These Terms do not
          change that.
        </li>
        <li>
          <strong>Privacy.</strong>
          We handle customer data as described in our <.link
            navigate={~p"/privacy"}
            class="font-semibold text-o-accent underline"
          >Privacy Policy</.link>.
        </li>
      </ul>

      <h3>8. Founding Merchant Program</h3>
      <p>
        A Founding seat locks in a low per-Order fee for as long as you hold the seat. You keep the
        seat by helping grow the network in your area.
      </p>
      <ul>
        <li>
          <strong>Locked rate.</strong> Your rate is shown in your account when you claim the seat.
          Earlier seats in an area receive lower rates. No seat will ever exceed $1.00 per Order.
        </li>
        <li>
          <strong>Area.</strong> Either a zip code or a 2-mile radius around your store, as we set
          for your seat.
        </li>
        <li>
          <strong>Requirements.</strong> You agree to keep at least 5 active drivers on the
          Platform whom you referred, and to refer the number of other restaurant owners who join
          that is shown in your account. Referrals of owners located farther away may count double,
          as shown in your account.
        </li>
        <li>
          <strong>Referral tracking.</strong> Referrals are tracked through your referral link or
          code. We determine whether a referral qualifies.
        </li>
        <li>
          <strong>Loss of seat.</strong> If you do not meet these requirements, we will notify you
          and give you 30 days to correct it. If it is not corrected, your seat ends and you move to
          our standard fee, which will never exceed $1.00 per Order.
        </li>
        <li>
          <strong>Non-transferable.</strong> A Founding seat belongs to your business at that
          location and may not be sold or transferred without our written consent.
        </li>
      </ul>

      <h3>9. Names, Logos and Conduct</h3>
      <p>
        You grant us permission to display your business name, logo, menu and photos on the
        Platform and in our marketing for the duration of this agreement.
      </p>
      <ul>
        <li>
          <strong>Your content.</strong> You confirm that you own, or have the right to use, the
          photos, logos and text you provide to us.
        </li>
        <li>
          <strong>Our brand.</strong> You may state that you are "on {@company}" and use the
          stickers, bag inserts and materials we provide. You may not alter our logo or suggest that
          we are partners in or owners of your business.
        </li>
        <li>
          <strong>Our Platform.</strong> The Platform, its software and its data belong to us. You
          may not copy it, extract data from it, or attempt to circumvent how it works.
        </li>
        <li>
          <strong>Honest use.</strong> Fake Orders, fake reviews and any unlawful use of the
          Platform are prohibited.
        </li>
      </ul>

      <h3>10. Responsibility and Limitation of Liability</h3>
      <p>
        Each party is responsible for its own part. You are responsible for claims relating to your
        food; we are responsible for claims relating to our Platform.
      </p>
      <ul>
        <li>
          <strong>Indemnity.</strong> If a third party brings a claim against us arising from your
          food, your business, or your breach of these Terms or the law, you will cover our
          resulting costs. This includes foodborne illness, allergic reactions and inaccurate menu
          information.
        </li>
        <li>
          <strong>Insurance.</strong> You will maintain general liability insurance, including
          product and food liability coverage, appropriate for a restaurant business, and provide
          proof on request.
        </li>
        <li>
          <strong>Platform provided "as is".</strong> We work to keep the Platform running reliably,
          but we do not guarantee that it will be free of errors or interruptions.
        </li>
        <li>
          <strong>Limitation of liability.</strong> To the extent permitted by law, we are not
          liable for lost profits or indirect losses. Our total liability to you is limited to the
          greater of the fees you paid us in the 12 months before the claim, or $100.
        </li>
      </ul>

      <h3>11. Termination and Changes</h3>
      <p>
        You may stop using the Platform at any time. We may end this agreement or suspend your
        account at any time, with or without cause.
      </p>
      <ul>
        <li>
          <strong>How to terminate.</strong>
          Notify us in writing at <.terms_contact email={@email} />.
          We will stop sending you Orders within 2 business days.
        </li>
        <li>
          <strong>Immediate suspension.</strong> We may suspend your account immediately for
          food-safety issues, fraud, repeated complaints or unlawful activity.
        </li>
        <li>
          <strong>After termination.</strong> You will complete any Orders already accepted. We will
          pay what we owe you, less any amounts you owe us. Sections 4 (as to amounts owed), 7, 9,
          10 and 12 survive termination.
        </li>
        <li>
          <strong>Changes to these Terms.</strong> We may update these Terms. We will post the new
          version with a new version number and date and notify you at least 30 days before it
          takes effect. Continued use of the Platform after that date means you accept the new
          version.
        </li>
        <li>
          <strong>Records.</strong> We keep a record of which version of these Terms you accepted
          and when.
        </li>
      </ul>

      <h3>12. Disputes and General Terms</h3>
      <p>
        If a disagreement arises, we will first try to resolve it informally. {@state &&
          "These Terms are governed by the laws of the State of #{@state}."}
      </p>
      <ul>
        <li>
          <strong>Informal resolution.</strong> Email us at <.terms_contact email={@email} /> with
          a description of the issue. Both parties will work in good faith to resolve it within 30
          days.
        </li>
        <li>
          <strong>Entire agreement.</strong> These Terms, together with any written agreement
          between us, are the entire agreement between the parties.
        </li>
        <li>
          <strong>Severability.</strong> If any part of these Terms is found invalid, the remainder
          stays in effect.
        </li>
        <li>
          <strong>No waiver.</strong> Our failure to enforce a provision does not waive our right
          to enforce it later.
        </li>
        <li>
          <strong>Assignment.</strong> You may not transfer this agreement without our consent. We
          may transfer it in connection with a sale, merger or renaming of our company.
        </li>
        <li>
          <strong>Notices.</strong> We send notices to the email address on your account. You may
          send notices to <.terms_contact email={@email} />{@address && " or to #{@address}"}.
        </li>
      </ul>

      <p class="border-t border-o-line pt-4 text-o-muted">
        Contact: {@company}{@address && " · #{@address}"} · <.terms_contact email={@email} />
      </p>
    </div>
    """
  end

  # The contact email from /a/sitesettings, or the Contact page while none is set.
  attr :email, :string, default: nil

  defp terms_contact(%{email: nil} = assigns) do
    ~H"""
    <.link navigate={~p"/contact"} class="font-semibold text-o-accent underline">our Contact page</.link>
    """
  end

  defp terms_contact(assigns) do
    ~H"""
    <a href={"mailto:#{@email}"} class="font-semibold text-o-accent underline">{@email}</a>
    """
  end
end
