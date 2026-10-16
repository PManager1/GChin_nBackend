defmodule UdoWeb.OwnerLive do
  use UdoWeb, :live_view

  # Founding seats pitch for restaurant owners (copied from testPages/New/bigshift-owner-page.html).
  # Seat lookup, fee calculator and forms run in the browser (.OwnerPage hook). No made-up counts
  # or restaurants: any US zip gets the claim form, a code from any other country gets the
  # waitlist. Both forms push to the server and are saved as leads (Udo.Leads.claim_restaurant/1,
  # the same as /claimstore, and join_waitlist/1). After a claim the owner goes to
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
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link
      rel="stylesheet"
      href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600;700&family=JetBrains+Mono:wght@400;600&display=swap"
    />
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

    <div id="owner-page" data-company={@company} phx-hook=".OwnerPage" phx-update="ignore">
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
              <h1 class="font-o-display font-extrabold text-[2.6rem] sm:text-6xl leading-[1.02] tracking-tight">Keep what you cook.<br><span class="text-o-accentink">0% commission.</span><br><span class="whitespace-nowrap">Not 30%.</span></h1>

                   <p class="mt-6 text-lg text-o-muted max-w-xl">{@company} is delivery built for independent restaurants. You pay <strong class="text-o-ink">no commission</strong>. Customers pay us a flat $1 per order instead. The first restaurants in each zip code to finish 10 deliveries become <strong class="text-o-ink"> founding restaurants</strong> and get the founder's direct cell.</p>
              <p id="owner-area" class="mt-3 text-sm text-o-muted max-w-xl">Starting in Washington, DC. Claim your restaurant anywhere in the US; we'll open your area as restaurants join.</p>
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




            <!-- Seat lookup -->
                        <!-- Join card -->
            <div class="relative overflow-hidden min-w-0 rounded-3xl border border-o-line bg-gradient-to-br from-o-surface to-o-tint shadow-[0_24px_50px_-28px_rgba(0,0,0,.45)] p-6 sm:p-8">
              <div class="pointer-events-none absolute -top-16 -right-16 h-44 w-44 rounded-full bg-o-accent opacity-10 blur-2xl" aria-hidden="true"></div>

              <div class="relative">
                <p class="inline-flex items-center gap-2 rounded-full border border-o-line bg-o-surface px-3 py-1 font-o-mono text-[11px] uppercase tracking-[0.16em] text-o-accentink">
                  <span class="live-dot h-1.5 w-1.5 rounded-full bg-o-accent" aria-hidden="true"></span>
                  Open to every restaurant
                </p>

                <h3 class="font-o-display font-bold text-2xl sm:text-3xl tracking-tight leading-tight mt-4">Ready to join?</h3>
                <p class="text-o-muted mt-2">Takes 30 seconds. Jay usually calls within minutes to get your menu live.</p>

                <a href="/claimstore"
                   class="group mt-6 flex w-full items-center justify-center gap-2 rounded-full bg-o-accent text-o-accentfg px-6 py-4 text-lg font-semibold shadow-lg transition duration-200 hover:-translate-y-0.5 hover:shadow-xl focus:outline-none focus-visible:ring-2 focus-visible:ring-o-accent focus-visible:ring-offset-2">
                  Join BigShift
                  <svg class="h-5 w-5 transition-transform duration-200 group-hover:translate-x-1" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 10h12M11 5l5 5-5 5"/></svg>
                </a>
              </div>
            </div>
          </section>

          <!-- Calculator -->
          <section id="calc" class="py-14 border-t border-o-line">
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">
              See how much the big apps take from you.
            </h2>
            <p class="mt-3 text-o-muted max-w-xl">
              Put in your own numbers. Nothing is saved or sent anywhere.
            </p>

            <div class="mt-8 grid lg:grid-cols-[1fr_1.1fr] gap-8 items-start">
              <!-- Inputs -->
              <div class="min-w-0 grid gap-8">
                <div>
                  <div class="flex items-center justify-between gap-3">
                    <label for="cOrders" class="text-sm font-semibold">Delivery orders</label>
                    <div
                      class="flex rounded-full border border-o-line bg-o-surface p-0.5 text-xs font-semibold"
                      role="group"
                      aria-label="Orders per"
                    >
                      <button
                        type="button"
                        class="cursor-pointer seg rounded-full px-3 py-1"
                        data-per="day"
                        aria-pressed="true"
                      >per day</button>
                      <button
                        type="button"
                        class="cursor-pointer seg rounded-full px-3 py-1"
                        data-per="week"
                        aria-pressed="false"
                      >per week</button>
                    </div>
                  </div>
                  <input
                    id="cOrders"
                    class="num mt-1"
                    type="number"
                    inputmode="numeric"
                    min="0"
                    step="1"
                    value="20"
                  />
                </div>
                <div>
                  <label for="cAvg" class="text-sm font-semibold">Average order size</label>
                  <div class="flex items-baseline gap-1">
                    <span class="font-o-display font-bold text-2xl text-o-muted">$</span><input
                      id="cAvg"
                      class="num mt-1"
                      type="number"
                      inputmode="decimal"
                      min="0"
                      step="0.5"
                      value="30"
                    />
                  </div>
                </div>
                <div>
                  <div class="flex justify-between items-baseline">
                    <label for="cRate" class="text-sm font-semibold">What your app charges you</label><span
                      class="font-o-display font-bold text-2xl tnum"
                      id="cRateOut"
                    >30%</span>
                  </div>
                  <input
                    id="cRate"
                    type="range"
                    min="10"
                    max="35"
                    step="1"
                    value="30"
                    class="w-full mt-3"
                  />
                  <div class="flex justify-between font-o-mono text-[11px] text-o-muted mt-1">
                    <span>10%</span><span>35%</span>
                  </div>
                </div>
                <div>
                  <div class="text-sm font-semibold" id="seatLabel">Your {@company} seat</div>
                  <div
                    class="grid grid-cols-4 gap-2 mt-3"
                    role="radiogroup"
                    aria-labelledby="seatLabel"
                  >
                    <button
                      type="button"
                      class="cursor-pointer tier rounded-full border border-o-line py-2 text-sm font-semibold"
                      data-fee="0"
                      aria-checked="true"
                      role="radio"
                    >0%</button>
                    <button
                      type="button"
                      class="cursor-pointer tier rounded-full border border-o-line py-2 text-sm font-semibold"
                      data-fee="0.25"
                      aria-checked="false"
                      role="radio"
                    >25¢</button>
                    <button
                      type="button"
                      class="cursor-pointer tier rounded-full border border-o-line py-2 text-sm font-semibold"
                      data-fee="0.5"
                      aria-checked="false"
                      role="radio"
                    >50¢</button>
                    <button
                      type="button"
                      class="cursor-pointer tier rounded-full border border-o-line py-2 text-sm font-semibold"
                      data-fee="1"
                      aria-checked="false"
                      role="radio"
                    >$1</button>
                  </div>
                  <p class="text-xs text-o-muted mt-2">
                    Seats 1–5 in your zip: 0%. Seats 6–10: 25¢. Seats 11–15: 50¢. After that: never more than $1.
                  </p>
                </div>
              </div>

              <!-- Receipt -->
              <div class="ticket rounded-b-2xl px-6 sm:px-8 pt-9 pb-7 font-o-mono text-sm min-w-0">
                <div class="text-center font-semibold tracking-widest">YOUR MONTH</div>
                <div class="text-center text-o-muted text-xs mt-1 tnum" id="rOrders"></div>
                <div class="perf my-5"></div>
                <div class="grid gap-2.5 tnum">
                  <div class="flex justify-between gap-3">
                    <span>Food sales</span><span id="rSales"></span>
                  </div>
                  <div class="flex justify-between gap-3 text-o-hot">
                    <span>Big app takes (<span id="rRate"></span>)</span><span id="rBig"></span>
                  </div>
                  <div class="flex justify-between gap-3">
                    <span>{@company} (your seat)</span><span id="rFee"></span>
                  </div>
                  <div class="flex justify-between gap-3 text-o-muted">
                    <span>Card processing (2.9% + 30¢)</span><span id="rCard"></span>
                  </div>
                </div>
                <div class="perf my-5"></div>
                <div class="font-o-body text-sm text-o-muted">
                  Money you lose to the big app, and keep with {@company}
                </div>
                <div class="grid grid-cols-2 gap-4 mt-3">
                  <div>
                    <div class="text-xs text-o-muted">Per month</div><div
                      class="font-o-display font-extrabold text-3xl text-o-accentink tnum"
                      id="rMonth"
                    >
                    </div>
                  </div>
                  <div>
                    <div class="text-xs text-o-muted">Per year</div><div
                      class="font-o-display font-extrabold text-3xl text-o-accentink tnum"
                      id="rYear"
                    >
                    </div>
                  </div>
                </div>
                <div class="mt-5 rounded-xl bg-o-tint px-4 py-4">
                  <div class="text-xs text-o-muted">In 5 years</div>
                  <div
                    class="font-o-display font-extrabold text-5xl sm:text-6xl text-o-accentink tnum leading-none mt-1"
                    id="r5"
                  >
                  </div>
                </div>
                <p class="font-o-body text-sm font-semibold mt-5" id="rWait"></p>
                <div class="perf my-5"></div>
                <p class="font-o-body text-sm" id="rBad"></p>
              </div>
            </div>
            <p class="text-xs text-o-muted mt-4 max-w-2xl">
              Estimate only. Big app rates depend on your plan, and some plans include card processing in their fee. A month here is 365 ÷ 12 days.
            </p>
          </section>

          <!-- Why now -->
          <section class="py-16 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Why now</p>
            <p class="font-o-display font-bold text-2xl sm:text-3xl tracking-tight">We're the underdog. So are you.</p>
            <p class="mt-2 mb-8 text-o-muted max-w-xl">Goliath is big, slow and greedy. David only needed one good shot. Together, we're the shot.</p>
            <h2 class="font-o-display font-bold text-4xl sm:text-6xl tracking-tight leading-[1.02] max-w-3xl">They take 40% of your profit. It's time we take it back.</h2>
            <p class="mt-5 text-o-muted max-w-xl">That's over 40% of your gross profit, what's left after food costs. On a $30 order you clear about $1.50. They take $9.</p>

            <!-- Small pays more -->
            <div class="mt-14 pt-12 border-t border-o-line">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Same app. Different price.</p>
              <h3 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">The chains got a discount. You got the bill.</h3>
              <p class="mt-4 text-o-muted max-w-xl">The big chains negotiated their way down to as little as 11.6%. The corner pho shop, the family taqueria, the diner that’s been open 20 years: you pay up to 30%. Same app. Same drivers. The only difference is you’re small, so they charge you more. Alone, you can’t negotiate. Together, we don’t have to. 
              
              </p>
              <div class="mt-8 grid md:grid-cols-2 gap-5 max-w-3xl">
                <div class="rounded-2xl bg-o-accent text-o-accentfg p-6">
                  <div class="font-o-mono text-xs opacity-80">You · the corner restaurant</div>
                  <div class="font-o-display font-bold text-6xl sm:text-7xl mt-3 tnum">up to 30%</div>
                </div>
                <div class="rounded-2xl border border-o-line bg-o-surface p-6">
                  <div class="font-o-mono text-xs text-o-muted">Biggest chains</div>
                  <div class="font-o-display font-bold text-4xl mt-3 text-o-muted tnum">as low as 11.6%</div>
                </div>
              </div>
              <p class="text-xs text-o-muted mt-6 font-o-mono">Reported DoorDash terms for McDonald's on some orders. Big-app rates vary by plan and market.</p>
              <p class="font-o-display font-bold text-xl sm:text-2xl mt-8">Alone, you can't negotiate. Together, we don't have to. <a href="#claim" class="text-o-accentink underline underline-offset-4">Make the shift.</a></p>
            </div>

            <div class="mt-14 grid md:grid-cols-2 gap-5">
              <div class="rounded-2xl border border-o-line bg-o-surface p-6">
                <div class="font-o-mono text-xs text-o-muted">"But the apps bring us customers."</div>
                <p class="font-o-display font-bold text-2xl mt-3 leading-snug">When everyone on social media is talking about {@company}, guess where your customers order now?</p>
              </div>
              <div class="rounded-2xl bg-o-ink text-o-bg p-6">
                <div class="font-o-mono text-xs opacity-70">Catering</div>
                <p class="font-o-display font-bold text-2xl mt-3 leading-snug">Uber is buying ezCater for $2.3 billion. Who do you think pays that back?</p>
                <p class="text-sm opacity-80 mt-3">{@company} takes catering orders too, at 0% commission.</p>
              </div>
            </div>
          </section>

            <!-- Founding deal -->
          <section class="py-16 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">The founding race</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">Every restaurant pays 0%. The first in your zip become founding restaurants.</h2>
            <div class="mt-8 grid sm:grid-cols-3 gap-4">
              <div class="rounded-2xl bg-o-accent text-o-accentfg p-5"><div class="font-o-mono text-xs opacity-80">Every restaurant</div><div class="font-o-display font-bold text-4xl mt-2">0%</div><p class="text-sm opacity-85 mt-1">commission on every order</p></div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-5"><div class="font-o-mono text-xs text-o-muted">To go founding</div><div class="font-o-display font-bold text-4xl mt-2 tnum">10</div><p class="text-sm text-o-muted mt-1">deliveries, first in your zip</p></div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-5"><div class="font-o-mono text-xs text-o-muted">Founding restaurants get</div><div class="font-o-display font-bold text-4xl mt-2">Jay's cell</div><p class="text-sm text-o-muted mt-1">a direct line to the founder</p></div>
            </div>
            <p class="font-o-display font-bold text-xl sm:text-2xl mt-8">Be first in your zip, not last.</p>
            <p class="font-o-display font-bold text-xl sm:text-2xl mt-4">Don't wait. Every month you wait, the big apps keep about <span class="text-o-accentink tnum">$4,763</span> of your money.</p>
            <p class="text-sm text-o-muted mt-1">Example: 20 orders a day, $30 average, 30% commission.</p>

            <div class="mt-14 grid gap-3 max-w-3xl text-o-muted">
              <p>We don't spend millions on ads like the big apps. That's how we keep you at 0%. Instead, restaurants help us grow by bringing in drivers and neighbors.</p>
              <p>Anyone can join at 0%. Founding status is for owners who want to build their block, not people who sign up and disappear.</p>
              <p>Drivers you refer know your kitchen, get first pick of your orders, and stay. Drivers from ads leave when a better offer shows up.</p>
            </div>

            <div class="mt-10 grid lg:grid-cols-[1fr_1.3fr] gap-10">
              <div>
                <h3 class="font-o-display font-bold text-3xl tracking-tight leading-tight">Four steps to founding restaurant.</h3>
                <p class="text-o-muted mt-4">You pay 0% from your first order. Founding status goes to the first restaurants in your zip to finish step 3.</p>
              </div>
              <ol class="grid gap-3">
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">01</span><div><div class="font-semibold">Sign up</div><div class="text-sm text-o-muted">Jay calls you to set it up.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">02</span><div><div class="font-semibold">Get your menu live</div><div class="text-sm text-o-muted">Paste your link. We import it in about a minute.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">03</span><div><div class="font-semibold">Finish your first 10 deliveries</div><div class="text-sm text-o-muted">Hand drivers your counter card and put a slip in every bag. That's how the orders come.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">04</span><div><div class="font-semibold">Become a founding restaurant</div><div class="text-sm text-o-muted">You get the founder's direct cell.</div></div></li>
              </ol>
            </div>
            <div class="mt-8 rounded-2xl bg-o-tint p-5 text-[15px]">Bring in <strong>5 restaurants</strong> and you become your area's <strong>zone leader</strong>: top spot in the app and the founder's direct cell. Drivers you refer get <strong>first pick of your orders</strong>.</div>
          </section>

          <!-- Promises -->
          <section id="promises" class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Promises in writing</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">You don't have to trust us. It's in the contract.</h2>
            <div class="mt-8 grid sm:grid-cols-2 gap-x-10 gap-y-6 max-w-4xl">
              <div><h3 class="font-semibold text-lg">Your rate can't go up</h3><p class="text-o-muted mt-1">Whatever seat you lock, 0%, 25¢ or 50¢, is in your signed agreement for life.</p></div>
              <div><h3 class="font-semibold text-lg">Never more than $1</h3><p class="text-o-muted mt-1">If restaurants that join later are ever charged, it will never be more than $1 per order.</p></div>
              <div><h3 class="font-semibold text-lg">Same prices as your store</h3><p class="text-o-muted mt-1">With no commission to cover, you don't need to mark up. We ask every restaurant to keep in-store prices.</p></div>
              <div><h3 class="font-semibold text-lg">No lock-in</h3><p class="text-o-muted mt-1">No exclusivity, no cancellation fee. Keep DoorDash and Uber Eats running—let’s take over the neighborhood together</p></div>
              <div><h3 class="font-semibold text-lg">Real people, no gatekeepers</h3><p class="text-o-muted mt-1">Call us. Our team answers. Founding restaurants get the founder's direct cell. Let's not waste time.</p></div>
              <div><h3 class="font-semibold text-lg">We build what you need</h3><p class="text-o-muted mt-1">Tell us what your kitchen needs. Our team builds what owners ask for.</p></div>
            </div>
            <p class="text-xs text-o-muted mt-6 font-o-mono">Draft terms · final wording pending legal review</p>
          </section>

          <!-- Driver crew -->
          <section class="grid md:grid-cols-[1.1fr_1fr] gap-10 items-center py-14 border-t border-o-line">
            <div class="min-w-0">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Refer drivers</p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">The drivers already stand at your counter. Refer five.</h2>
              <p class="mt-4 text-o-muted max-w-lg">We send you a counter card with your own QR code. When a DoorDash or Uber Eats driver is waiting on an order, point to it. Drivers you refer get first pick of your orders, so your food goes out with people who know your kitchen.</p>
              <ul class="mt-5 flex flex-col gap-2 text-sm">
                <li class="flex gap-3"><span class="font-o-mono text-o-accentink">→</span>5 active drivers lock your seat and keep you first pick</li>
                <li class="flex gap-3"><span class="font-o-mono text-o-accentink">→</span>Drivers keep 100% of the delivery fee</li>
                <li class="flex gap-3"><span class="font-o-mono text-o-accentink">→</span>Drivers keep 100% of every tip</li>
              </ul>
            </div>
            <!-- Counter card preview -->
            <div class="justify-self-center w-full max-w-xs rounded-3xl bg-o-accent text-o-accentfg p-6 text-center shadow-[0_18px_40px_-20px_color-mix(in_srgb,var(--accent)_60%,transparent)]">
              <div class="font-o-mono text-[11px] uppercase tracking-[0.2em] opacity-70">Drivers · read this</div>
              <div class="font-o-display font-extrabold text-2xl leading-tight mt-2">Earn more on our orders.</div>
              <div class="mx-auto mt-5 w-36 h-36 rounded-xl bg-o-surface p-2" aria-label="Sample QR code">
                <canvas id="qr" width="132" height="132" class="w-full h-full"></canvas>
              </div>
              <div class="mt-4 text-sm">Scan to drive with {@company}. Referred by <strong>your restaurant</strong>.</div>
              <div class="font-o-mono text-[11px] opacity-70 mt-1">Keep 100% of the delivery fee and tips</div>
            </div>
          </section>

          <!-- Who's behind this -->
          <section class="py-14 border-t border-o-line">
            <div class="max-w-2xl">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Who's behind this</p>
              <p class="font-o-display text-2xl sm:text-3xl leading-snug font-medium">" 
              No investors. No fee hikes. <br/><br/>
              
               {@company} was founded by a U.S. Army veteran who worked inside the major delivery apps and saw corporate greed drive every decision. Margins in this industry are razor-thin, but helping new restaurant entrepreneurs and hardworking drivers is worth it. We love this work.

                    

                <br/><br/>
            Founding restaurants get the founder’s direct cell. No gatekeepers. No wasted time.
            <br/><br/>
            Lets get started ?
            "</p>
              <p class="mt-4 text-o-muted">The {@company} team</p>
            </div>
          </section>

          <!-- Claim flow -->
          <section id="claim" class="py-14 border-t border-o-line">
            <div class="max-w-2xl mx-auto rounded-2xl bg-o-surface border border-o-line overflow-hidden">
              <div class="bg-o-tint px-5 sm:px-6 py-3 flex flex-wrap items-center justify-between gap-2 text-sm">
                <span class="font-semibold">Claim your founding seat</span>
              </div>
              <div class="p-5 sm:p-6" id="flow"></div>
            </div>
          </section>
        </main>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".OwnerPage">
      export default {
        mounted() {
          const root = this.el;
          const hook = this;
          const $ = (s) => root.querySelector(s);
          const company = root.dataset.company;
          const esc = (s) => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
          // Any US zip can claim. Codes from other countries get the waitlist.
          const isUS = zip => /^\d{5}$/.test(zip);
          const input = 'mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5';

          // Lookup box takes any US, Canada or Europe code (letters, digits, space, dash, max 10).
          // Also covers pasted text.
          root.addEventListener('input', e => {
            if (e.target.id === 'zip') e.target.value = e.target.value.replace(/[^A-Za-z0-9 -]/g, '').slice(0, 10);
          });

          // ---- Seat lookup: US zip → claim form, anywhere else → waitlist ----
          $('#lookup').addEventListener('submit', e => { e.preventDefault(); show($('#zip').value.trim()); });

          function show(zip) {
            const out = $('#result');
            if (!zip) {
              out.innerHTML = `<p class="text-o-hot text-sm">Enter your zip or postal code.</p>`; return;
            }
            if (isUS(zip)) {
              out.innerHTML = `
                <div class="font-o-display font-bold text-2xl">Founding seats are open in ${esc(zip)}.</div>
                <p class="text-o-muted text-sm mt-2">Be one of the first. Seats 1–5 in each zip pay 0%, seats 6–10 pay 25¢ and seats 11–15 pay 50¢ an order, for life. Jay confirms your seat and rate on the call.</p>
                <a href="#claim" id="claimBtn" class="cursor-pointer mt-5 block text-center rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Claim a founding seat</a>`;
              return;
            }
            out.innerHTML = `
              <div class="rounded-xl border border-dashed border-o-line p-5">
                <div class="font-o-display font-bold text-xl">We're not there yet</div>
                <p class="text-o-muted text-sm mt-2">Join the waitlist and you'll be first in line when founding seats open in your area.</p>
                <form id="wait" class="mt-4 grid gap-2">
                  <label for="waitEmail" class="sr-only">Email</label>
                  <input id="waitEmail" type="email" required maxlength="160" placeholder="you@restaurant.com" class="min-w-0 rounded-lg border border-o-line bg-o-bg px-3 py-2">
                  <label for="waitCity" class="sr-only">City</label>
                  <input id="waitCity" required maxlength="80" placeholder="City, e.g. Toronto" class="min-w-0 rounded-lg border border-o-line bg-o-bg px-3 py-2">
                  <button class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-4 py-2 font-semibold">Join waitlist</button>
                  <p id="waitErr" class="text-sm text-o-hot" hidden></p>
                </form>
                <p id="waitMsg" class="text-sm text-o-accentink mt-2" hidden>You're on the list. We'll email you when seats open near you.</p>
              </div>`;
            $('#wait').addEventListener('submit', e => {
              e.preventDefault();
              const btn = e.target.querySelector('button'); btn.disabled = true;
              hook.pushEvent('join_waitlist', { email: $('#waitEmail').value, city: $('#waitCity').value, zip }, reply => {
                btn.disabled = false;
                if (reply && reply.ok) { e.target.hidden = true; $('#waitMsg').hidden = false; }
                else { const er = $('#waitErr'); er.textContent = (reply && reply.error) || 'Something went wrong.'; er.hidden = false; }
              });
            });
          }

          // ---- Fee calculator (moved from /how): runs in the browser, nothing is saved ----
          const usd = n => '$' + Math.round(n).toLocaleString('en-US');
          const usd2 = n => '$' + n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
          let per = 'day';
          let seatFee = 0;
          const DAYS_PER_MONTH = 365 / 12;

          function calc() {
            const raw = Math.max(0, parseFloat($('#cOrders').value) || 0);
            const avg = Math.max(0, parseFloat($('#cAvg').value) || 0);
            const rate = +$('#cRate').value / 100;
            const fee = seatFee;
            const ordersMonth = per === 'day' ? raw * DAYS_PER_MONTH : raw * 52 / 12;
            const sales = ordersMonth * avg;
            const big = sales * rate;
            const ours = ordersMonth * fee;
            const card = ordersMonth * (avg * 0.029 + 0.30);
            const lose = Math.max(0, big - ours - card);
            $('#cRateOut').textContent = Math.round(rate * 100) + '%';
            $('#rRate').textContent = Math.round(rate * 100) + '%';
            $('#rOrders').textContent = `${Math.round(ordersMonth).toLocaleString('en-US')} orders × ${usd2(avg)}`;
            $('#rSales').textContent = usd(sales);
            $('#rBig').textContent = '−' + usd(big);
            $('#rFee').textContent = ours ? '−' + usd(ours) : '$0';
            $('#rCard').textContent = '−' + usd(card);
            $('#rMonth').textContent = usd(lose);
            $('#rYear').textContent = usd(lose * 12);
            $('#r5').textContent = usd(lose * 60);
            $('#rWait').innerHTML = lose > 0 ? `Every month you wait costs you about <span class="text-o-accentink">${usd(lose)}</span>. Don't wait.` : '';
            const oneBad = Math.max(1, Math.round(ordersMonth / 100));
            const left = lose - oneBad * avg;
            $('#rBad').innerHTML = ordersMonth < 1 ? '' :
              `Even if <strong>1 in 100</strong> orders goes wrong and you pay for it (${oneBad} × ${usd2(avg)}), you still keep <strong class="text-o-accentink">${usd(Math.max(0, left))}</strong> more a month.`;
          }
          ['#cOrders', '#cAvg', '#cRate'].forEach(s => $(s).addEventListener('input', calc));
          root.querySelectorAll('.tier').forEach(b => b.addEventListener('click', () => {
            seatFee = +b.dataset.fee;
            root.querySelectorAll('.tier').forEach(x => x.setAttribute('aria-checked', String(x === b)));
            calc();
          }));
          root.querySelectorAll('.seg').forEach(b => b.addEventListener('click', () => {
            if (b.dataset.per === per) return;
            const v = parseFloat($('#cOrders').value) || 0;
            per = b.dataset.per;
            $('#cOrders').value = per === 'week' ? Math.round(v * 7) : Math.round(v / 7);
            root.querySelectorAll('.seg').forEach(x => x.setAttribute('aria-pressed', String(x === b)));
            calc();
          }));
          calc();

          // ---- Claim form: saved on the server (Udo.Leads.claim_restaurant/1), then /merchant ----
          function renderFlow() {
            const f = $('#flow');
            f.innerHTML = `
              <h2 class="font-o-display font-bold text-2xl">Claim a founding seat</h2>
              <p class="text-o-muted text-sm mt-1">Takes 30 seconds. Jay usually calls within minutes and confirms your seat and rate on the call.</p>
              <form id="f0" class="mt-5 grid gap-3">
                <div><label for="cName" class="text-sm font-semibold">Your name</label>
                  <input id="cName" required maxlength="60" class="${input}" placeholder="First and last name"></div>
                <div><label for="cRest" class="text-sm font-semibold">Restaurant name</label>
                  <input id="cRest" required maxlength="60" class="${input}" placeholder="Your restaurant"></div>
                <div><label for="cPhone" class="text-sm font-semibold">Mobile number <span class="font-normal text-o-muted">(we will call you)</span></label>
                  <input id="cPhone" type="tel" required data-phone autocomplete="tel" class="${input}" placeholder="202-555-0147"></div>
                <div class="relative"><label for="cStreet" class="text-sm font-semibold">Restaurant street address</label>
                  <input id="cStreet" required maxlength="120" autocomplete="off" class="${input}" placeholder="Start typing, e.g. 412 H St NE"
                    role="combobox" aria-autocomplete="list" aria-controls="cSuggest" aria-expanded="false">
                  <div id="cSuggest" role="listbox" hidden class="absolute z-20 mt-1 w-full overflow-hidden rounded-xl border border-o-line bg-o-surface shadow-lg"></div></div>
                <p id="cErr" class="text-sm text-o-hot" hidden></p>
                <button class="cursor-pointer mt-2 rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Claim a founding seat</button>
              </form>`;
            addressSuggestions();
            $('#f0').addEventListener('submit', e => {
              e.preventDefault();
              const btn = e.target.querySelector('button'); btn.disabled = true;
              const data = { name: $('#cName').value, restaurant: $('#cRest').value, phone: $('#cPhone').value, street: $('#cStreet').value.trim() };
              // On success go to /merchant to finish setup; the button stays disabled.
              hook.pushEvent('claim_seat', data, reply => {
                if (reply && reply.ok) { window.location.assign(reply.to); return; }
                btn.disabled = false;
                const er = $('#cErr'); er.textContent = (reply && reply.error) || 'Something went wrong.'; er.hidden = false;
              });
            });
          }

          // ---- Street box: Google suggestions from the server (addr_search / addr_pick) ----
          function addressSuggestions() {
            const box = $('#cStreet'), list = $('#cSuggest');
            let timer, asked = 0;
            const close = () => { list.hidden = true; list.innerHTML = ''; box.setAttribute('aria-expanded', 'false'); };
            box.addEventListener('input', () => {
              clearTimeout(timer);
              timer = setTimeout(() => {
                const n = ++asked;
                hook.pushEvent('addr_search', { q: box.value }, reply => {
                  // Only the newest answer counts; slower older ones are dropped.
                  if (n !== asked) return;
                  const items = (reply && reply.suggestions) || [];
                  if (!items.length) return close();
                  list.innerHTML = items.map(s =>
                    `<button type="button" role="option" data-id="${esc(s.place_id)}" data-label="${esc(s.description)}"
                      class="block w-full px-4 py-2.5 text-left text-sm text-o-ink hover:bg-o-tint focus:bg-o-tint">${esc(s.description)}</button>`).join('');
                  list.hidden = false; box.setAttribute('aria-expanded', 'true');
                });
              }, 300);
            });
            list.addEventListener('click', e => {
              const b = e.target.closest('button'); if (!b) return;
              asked++; close();
              box.value = b.dataset.label;
              hook.pushEvent('addr_pick', { place_id: b.dataset.id, label: b.dataset.label }, reply => {
                if (reply) box.value = String(reply.address).slice(0, 120);
              });
            });
            box.addEventListener('keydown', e => { if (e.key === 'Escape') close(); });
            root.addEventListener('click', e => { if (!e.target.closest('#cStreet, #cSuggest')) close(); });
          }

          // ---- Decorative sample QR ----
          function qr() {
            const c = $('#qr'), x = c.getContext('2d'), n = 25, s = c.width / n;
            x.clearRect(0, 0, c.width, c.height);
            const ink = getComputedStyle(root).getPropertyValue('--ink').trim() || '#15211B';
            let seed = 7; const rnd = () => (seed = (seed * 9301 + 49297) % 233280) / 233280;
            x.fillStyle = ink;
            const finder = (cx, cy) => { x.fillRect(cx*s, cy*s, 7*s, 7*s); x.clearRect((cx+1)*s, (cy+1)*s, 5*s, 5*s); x.fillRect((cx+2)*s, (cy+2)*s, 3*s, 3*s); };
            for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
              const inF = (i < 8 && j < 8) || (i > n-9 && j < 8) || (i < 8 && j > n-9);
              if (!inF && rnd() > 0.52) x.fillRect(i*s, j*s, s, s);
            }
            finder(0,0); finder(n-7,0); finder(0,n-7);
          }
          qr();

          renderFlow();
        }
      }
    </script>
    """
  end
end
