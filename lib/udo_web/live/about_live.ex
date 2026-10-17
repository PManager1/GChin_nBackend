defmodule UdoWeb.AboutLive do
  use UdoWeb, :live_view


  # Founding seats pitch for restaurant owners (copied from testPages/New/bigshift-owner-page.html).
  # Fee calculator, sample QR and claim form run in the browser (.OwnerPage hook). No made-up
  # counts or restaurants. The claim is saved as a lead (Udo.Leads.claim_restaurant/1, the same as
  # /claimstore). join_waitlist has no form on the page now. After a claim the owner goes to
  # /merchant?claim=TOKEN to log in and finish setup. ?ref=CODE is passed along with the claim.
  # The claim's street box gets Google address suggestions from the server (Udo.Geocoding),
  # like /claimstore, so the API key never reaches the browser. There is no zip box: the zip
  # comes from the picked address, or from Google's lookup of a typed one.
  # The company name comes from Udo.SiteVariables.
  # Page colors use "o-" prefixed Tailwind names (see app.css) so they don't clash with the site's.

  alias Udo.{Geocoding, Leads}

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: true,
       talk_to_jay_kind: "restaurant",
       company: Udo.SiteVariables.company_name(),
       ip: UdoWeb.ContactLive.visitor_ip(socket),
       places_session: Ecto.UUID.generate(),
       place: nil,
       ref: params["ref"] |> to_string() |> String.trim() |> String.upcase() |> String.slice(0, 30)
     ), layout: {UdoWeb.Layouts, :app}}
  end

  # Replies go back to the hook: %{ok: true, to: "/merchant?claim=..."} (the hook goes there) or
  # %{error: "message for the owner"}. No push_navigate here: LiveView drops a hook's reply when
  # the same event navigates, so the hook would get null and show "Something went wrong".
  @impl true
  def handle_event("claim_seat", params, socket) when is_map(params) do
    # No pick from the list: look up the typed address to get its zip and map point.
    place =
      socket.assigns.place ||
        case Geocoding.geocode_text(params["street"]) do
          {:ok, p} -> p
          {:error, _} -> nil
        end

    attrs = %{
      name: params["name"],
      phone: params["phone"],
      restaurant: params["restaurant"],
      address: params["street"],
      ref: socket.assigns.ref,
      place: place,
      page: "/owner",
      ip: socket.assigns.ip
    }

    case Leads.claim_restaurant(attrs) do
      {:ok, lead} ->
        {:reply, %{ok: true, to: ~p"/merchant?#{[claim: Leads.claim_token(lead)]}"}, socket}

      # There is no zip box here, so point the owner at the list instead.
      {:error, :invalid, "Enter a 5-digit zip code."} ->
        {:reply, %{error: "We couldn't find that address. Pick it from the list as you type."}, socket}

      {:error, :invalid, message} ->
        {:reply, %{error: message}, socket}

      {:error, :limited} ->
        {:reply, %{error: "Too many tries. Please wait a few minutes, or use Talk to Jay."}, socket}

      {:error, _} ->
        {:reply, %{error: "Something went wrong. Please try again, or use Talk to Jay."}, socket}
    end
  end

  # Typing in the street box: Google suggestions (3+ letters). Typing also drops an earlier
  # pick, so its map point can't belong to a different address.
  def handle_event("addr_search", %{"q" => q}, socket) when is_binary(q) do
    q = q |> String.trim() |> String.slice(0, 120)

    suggestions =
      if String.length(q) < 3, do: [], else: Geocoding.autocomplete(q, socket.assigns.places_session)

    {:reply, %{suggestions: suggestions}, assign(socket, place: nil)}
  end

  # Picked a suggestion: Google's full address goes back to the form; its map point and zip
  # are kept for the lead.
  def handle_event("addr_pick", %{"place_id" => place_id, "label" => label}, socket)
      when is_binary(place_id) and is_binary(label) do
    result = Geocoding.place_details(place_id, socket.assigns.places_session)
    # A details call ends the Places billing session; the next search starts a new one.
    socket = assign(socket, places_session: Ecto.UUID.generate())

    case result do
      {:ok, p} ->
        {:reply, %{address: p.formatted || label},
         assign(socket, place: Map.put(p, :place_id, place_id))}

      {:error, _} ->
        {:reply, %{address: label}, assign(socket, place: nil)}
    end
  end

  def handle_event("join_waitlist", params, socket) when is_map(params) do
    attrs = %{email: params["email"], city: params["city"], zip: params["zip"], ip: socket.assigns.ip}

    reply =
      case Leads.join_waitlist(attrs) do
        {:ok, _lead} -> %{ok: true}
        {:error, :invalid, message} -> %{error: message}
        {:error, :limited} -> %{error: "Too many tries. Please wait a few minutes."}
        {:error, _} -> %{error: "Something went wrong. Please try again."}
      end

    {:reply, reply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <style>
      #owner-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6;
      }
      [data-theme="dark"] #owner-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328; color-scheme: dark;
      }
      #owner-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #owner-page h1, #owner-page h2, #owner-page h3 { text-wrap: balance; }
      #owner-page .tnum { font-variant-numeric: tabular-nums; }
      #owner-page .ticket { background: var(--paper); border: 1px solid var(--line);
        -webkit-mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x; }
      #owner-page .perf { border-top: 2px dashed var(--line); }
      #owner-page .seat { width: 100%; aspect-ratio: 1; border-radius: 6px; }
      #owner-page .seat.taken { background: var(--ink); }
      #owner-page .seat.open { background: transparent; border: 2px solid var(--accent); }
      #owner-page .seat.mine { background: var(--accent); box-shadow: 0 0 0 2px var(--surface), 0 0 0 4px var(--accent); }
      #owner-page .num { width: 100%; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; padding: .35rem 0; color: var(--ink);
        font-family: "Bricolage Grotesque", ui-sans-serif, system-ui, sans-serif; font-weight: 700; font-size: 2rem; font-variant-numeric: tabular-nums; border-radius: 0; box-shadow: none; }
      #owner-page .num:focus { outline: none; border-bottom-color: var(--accent); }
      #owner-page .seg[aria-pressed="true"] { background: var(--ink); color: var(--bg); }
      #owner-page .tier[aria-checked="true"] { background: var(--accent); color: var(--accent-fg); border-color: var(--accent); }
      #owner-page input[type=range] { accent-color: var(--accent); }
      #owner-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @keyframes pulse-dot { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
      #owner-page .live-dot { animation: pulse-dot 1.6s ease-in-out infinite; }
      @media (prefers-reduced-motion: reduce) { #owner-page .live-dot { animation: none; } }
    </style>

    <%!-- No page hook here: /about has no calculator, claim form or QR. The .OwnerPage hook copied
         from /owner crashed on the missing elements and left the page stuck "loading". --%>
    <div id="owner-page" phx-update="ignore">
      <div class="px-4 sm:px-6">
        <!-- Nav -->
        <header class="max-w-6xl mx-auto flex items-center justify-between py-5">
          <.link navigate={~p"/"} class="cursor-pointer font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
          <nav class="flex items-center gap-3 sm:gap-5 text-sm">
            <a href="#promises" class="cursor-pointer hidden sm:inline text-o-muted hover:text-o-ink">Our promises</a>
            <a href="#claim" class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-5 py-2.5 font-semibold shadow-sm">Claim a seat</a>
          </nav>
        </header>

        <main id="top" class="max-w-6xl mx-auto">

          <!-- Hero -->
          <section class="grid lg:grid-cols-[1.1fr_1fr] gap-10 items-start pb-16">
            <div class="min-w-0 pt-2">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-4">For independent restaurants</p>
              <h1 class="font-o-display font-extrabold text-[2.6rem] sm:text-6xl leading-[1.02] tracking-tight">About </h1>

 <br/> <br/>
              <p class="mt-2 text-gray-600">It’s all about putting control back into the hands of the people actually doing the work.</p>
                    <br/>
                    <p class="mt-2 text-gray-600"> If you have better ideas on a model on how we can give more back to the drivers and the customers kindly feel free to write to us.</p>



              <div class="mt-8 grid grid-cols-2 gap-3 max-w-xs">
                <div class="rounded-2xl border border-o-line bg-o-surface p-3">
                  <div class="text-xs text-o-muted">Big apps</div>
                  <div class="font-o-display font-bold text-2xl tnum mt-1">15–30%</div>
                </div>
                <div class="rounded-2xl bg-o-accent text-o-accentfg p-3">
                  <div class="text-xs opacity-80">{@company}</div>
                  <div class="font-o-display font-bold text-2xl mt-1">0%</div>
                </div>
              </div>
            </div>

          </section>

         
 


 
        </main>
      </div>
    </div>

    """
  end
end
