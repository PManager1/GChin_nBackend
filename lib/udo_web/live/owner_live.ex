defmodule UdoWeb.OwnerLive do
  use UdoWeb, :live_view

  # Founding seats pitch for restaurant owners (copied from testPages/New/bigshift-owner-page.html).
  # Seat lookup, receipt slider and forms run in the browser (.OwnerPage hook). No made-up counts
  # or restaurants: a zip in an open area (Udo.Leads.open_zip?/1) gets the claim form, anything
  # else (any country) gets the waitlist. Both forms push to the server and are saved as leads
  # (Udo.Leads.claim_seat/1, join_waitlist/1). The invite link comes from the server after a claim.
  # The company name comes from Udo.SiteVariables.
  # Page colors use "o-" prefixed Tailwind names (see app.css) so they don't clash with the site's.

  alias Udo.Leads

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: true,
       talk_to_jay_kind: "restaurant",
       company: Udo.SiteVariables.company_name(),
       ip: UdoWeb.ContactLive.visitor_ip(socket)
     ), layout: {UdoWeb.Layouts, :app}}
  end

  # Replies go back to the hook: %{ok: true, ...} or %{error: "message for the owner"}.
  @impl true
  def handle_event("claim_seat", params, socket) when is_map(params) do
    attrs = %{
      name: params["name"],
      phone: params["phone"],
      restaurant: params["restaurant"],
      zip: params["zip"],
      menu_url: params["menu_url"],
      ip: socket.assigns.ip
    }

    reply =
      case Leads.claim_seat(attrs) do
        {:ok, %{ref_code: code}} ->
          %{ok: true, invite_url: UdoWeb.Endpoint.url() <> "/claimstore?ref=" <> code}

        {:error, :invalid, message} ->
          %{error: message}

        {:error, :limited} ->
          %{error: "Too many tries. Please wait a few minutes, or use Talk to Jay."}

        {:error, _} ->
          %{error: "Something went wrong. Please try again, or use Talk to Jay."}
      end

    {:reply, reply, socket}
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
      #owner-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @keyframes pulse-dot { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
      #owner-page .live-dot { animation: pulse-dot 1.6s ease-in-out infinite; }
      @media (prefers-reduced-motion: reduce) { #owner-page .live-dot { animation: none; } }
    </style>

    <div id="owner-page" data-company={@company} data-open-zips={Enum.join(Leads.open_zip_prefixes(), ",")} phx-hook=".OwnerPage" phx-update="ignore">
      <div class="px-4 sm:px-6">
        <!-- Nav -->
        <header class="max-w-6xl mx-auto flex items-center justify-between py-5">
          <.link navigate={~p"/"} class="cursor-pointer font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
          <nav class="flex items-center gap-3 sm:gap-5 text-sm">
            <a href="#books" class="cursor-pointer hidden sm:inline text-o-muted hover:text-o-ink">How the money splits</a>
            <a href="#promises" class="cursor-pointer hidden sm:inline text-o-muted hover:text-o-ink">Our promises</a>
            <a href="#claim" class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-5 py-2.5 font-semibold shadow-sm">Claim a seat</a>
          </nav>
        </header>

        <main id="top" class="max-w-6xl mx-auto">

          <!-- Hero -->
          <section class="grid lg:grid-cols-[1.1fr_1fr] gap-10 items-start pb-16">
            <div class="min-w-0 pt-2">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-4">Founding restaurants</p>
              <h1 class="font-o-display font-extrabold text-[2.6rem] sm:text-6xl leading-[1.02] tracking-tight">Keep what you cook.<br><span class="text-o-accentink">0% commission.</span> Not 30%.</h1>
              <p class="mt-6 text-lg text-o-muted max-w-xl">{@company} is delivery built for independent restaurants. You pay <strong class="text-o-ink">no commission</strong>. Customers pay us a flat $1 per order instead. Every zip code has 15 founding seats, and <strong class="text-o-ink">the first seats cost the least</strong>. Whatever you lock in is yours for life.</p>
              <div class="mt-8 grid grid-cols-2 sm:grid-cols-4 gap-3 max-w-xl">
                <div class="rounded-2xl border border-o-line bg-o-surface p-3">
                  <div class="text-xs text-o-muted">Big apps</div>
                  <div class="font-o-display font-bold text-2xl tnum mt-1">15–30%</div>
                </div>
                <div class="rounded-2xl bg-o-accent text-o-accentfg p-3">
                  <div class="text-xs opacity-80">Seats 1–5</div>
                  <div class="font-o-display font-bold text-2xl mt-1">0%</div>
                </div>
                <div class="rounded-2xl border border-o-line bg-o-surface p-3">
                  <div class="text-xs text-o-muted">Seats 6–10</div>
                  <div class="font-o-display font-bold text-2xl tnum mt-1">25¢</div>
                </div>
                <div class="rounded-2xl border border-o-line bg-o-surface p-3">
                  <div class="text-xs text-o-muted">Seats 11–15</div>
                  <div class="font-o-display font-bold text-2xl tnum mt-1">50¢</div>
                </div>
              </div>
              <p class="text-sm text-o-muted mt-3">Per order, locked for life. After seat 15: never more than $1.</p>
            </div>

            <!-- Seat lookup -->
            <div class="min-w-0 rounded-2xl bg-o-surface border border-o-line shadow-[0_18px_40px_-24px_rgba(0,0,0,.35)] p-5 sm:p-6" aria-live="polite">
              <form id="lookup" class="flex flex-col gap-2">
                <label for="zip" class="font-semibold">Check founding seats near you</label>
                <div class="flex gap-2">
                  <input id="zip" maxlength="10" autocomplete="postal-code" placeholder="Zip or postal code"
                    class="min-w-0 flex-1 rounded-full border border-o-line bg-o-bg px-4 py-3 font-o-mono tnum focus:outline-none focus:border-o-accent">
                  <button class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-5 font-semibold">Check</button>
                </div>
              </form>
              <div id="result" class="mt-5"></div>
            </div>
          </section>

          <!-- Open books -->
          <section id="books" class="grid md:grid-cols-[1fr_1.1fr] gap-10 items-center py-14 border-t border-o-line">
            <div class="min-w-0">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Open books</p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">Every order shows exactly where the money went.</h2>
              <p class="mt-4 text-o-muted max-w-lg">No commission, no "marketing fees." The customer pays our $1 and the driver's delivery fee. You only pay card processing. You see this split on every order in your dashboard. Move the slider to try your own order size.</p>
              <label for="orderAmt" class="block mt-6 text-sm font-semibold">Order subtotal: <span id="orderAmtOut" class="font-o-mono tnum">$30.00</span></label>
              <input id="orderAmt" type="range" min="10" max="120" step="1" value="30" class="w-full max-w-md mt-2 accent-[var(--accent)]">
            </div>
            <div class="ticket rounded-b-lg px-6 pt-8 pb-6 font-o-mono text-sm max-w-md w-full md:justify-self-end">
              <div class="text-center font-semibold tracking-widest">ORDER #4471 · CAPITOL HILL</div>
              <div class="text-center text-[11px] text-o-muted mt-1 font-sans">Example</div>
              <div class="text-center text-o-muted text-xs mt-1">Tue 7:42 PM · 1.6 mi</div>
              <div class="perf my-4"></div>
              <div class="flex flex-col gap-2 tnum" id="receipt"></div>
              <div class="perf my-4"></div>
              <div class="flex justify-between text-xs text-o-muted tnum" id="compare"></div>
            </div>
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
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">The founding deal</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">The first seats cost the least. Wait, and you pay more.</h2>
            <div class="mt-8 grid grid-cols-2 lg:grid-cols-4 gap-4">
              <div class="rounded-2xl bg-o-accent text-o-accentfg p-5"><div class="font-o-mono text-xs opacity-80">Seats 1–5</div><div class="font-o-display font-bold text-4xl mt-2">0%</div><p class="text-sm opacity-85 mt-1">for life</p></div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-5"><div class="font-o-mono text-xs text-o-muted">Seats 6–10</div><div class="font-o-display font-bold text-4xl mt-2 tnum">25¢</div><p class="text-sm text-o-muted mt-1">per order, for life</p></div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-5"><div class="font-o-mono text-xs text-o-muted">Seats 11–15</div><div class="font-o-display font-bold text-4xl mt-2 tnum">50¢</div><p class="text-sm text-o-muted mt-1">per order, for life</p></div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-5"><div class="font-o-mono text-xs text-o-muted">After that</div><div class="font-o-display font-bold text-4xl mt-2 tnum">≤ $1</div><p class="text-sm text-o-muted mt-1">per order, never more</p></div>
            </div>
            <p class="font-o-display font-bold text-xl sm:text-2xl mt-8">Would you rather pay 50¢ while the restaurant next door pays 0%?</p>
            <p class="font-o-display font-bold text-xl sm:text-2xl mt-4">Don't wait. Every month you wait, the big apps keep about <span class="text-o-accentink tnum">$4,763</span> of your money.</p>
            <p class="text-sm text-o-muted mt-1">Example: 20 orders a day, $30 average, 30% commission.</p>

            <div class="mt-14 grid gap-3 max-w-3xl text-o-muted">
              <p>We don't spend millions on ads like the big apps. That's how we keep you at 0%. Instead, restaurants help us grow by bringing in drivers and neighbors.</p>
              <p>This deal is for owners who want it. A 0% seat for life is worth a lot. We give it to restaurants that help their block grow, not to people who sign up and disappear.</p>
              <p>Drivers you refer know your kitchen, get first pick of your orders, and stay. Drivers from ads leave when a better offer shows up.</p>
            </div>

            <div class="mt-10 grid lg:grid-cols-[1fr_1.3fr] gap-10">
              <div>
                <h3 class="font-o-display font-bold text-3xl tracking-tight leading-tight">Claiming your seat is step one. Earning it is step two.</h3>
                <p class="text-o-muted mt-4">Finish these within 30 days and your rate locks for life. Need more time? You get one 2-week extension. After that, the seat goes to the next owner.</p>
              </div>
              <ol class="grid gap-3">
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">01</span><div><div class="font-semibold">Claim your seat</div><div class="text-sm text-o-muted">Jay calls you to set it up.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">02</span><div><div class="font-semibold">Get your menu live</div><div class="text-sm text-o-muted">Paste your link. We import it in about a minute.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">03</span><div><div class="font-semibold">Keep 5 active drivers</div><div class="text-sm text-o-muted">Active means at least 1 delivery in the last 14 days. If one leaves, you have 14 days to replace them.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">04</span><div><div class="font-semibold">Bring in 1 restaurant near you</div><div class="text-sm text-o-muted">Same zip or within 2 miles. Far away counts as half, so bring 2.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">05</span><div><div class="font-semibold">Finish your first 10 deliveries</div><div class="text-sm text-o-muted">Then your seat is locked.</div></div></li>
              </ol>
            </div>
            <div class="mt-8 rounded-2xl bg-o-tint p-5 text-[15px]">Bring in <strong>5 restaurants</strong> and you become your area's <strong>zone leader</strong>: our best deal for life, top spot in the app, and the founder's direct cell. Keep 5 active drivers and you keep <strong>first pick of drivers</strong>.</div>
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
          const openPrefixes = (root.dataset.openZips || '').split(',').filter(Boolean);
          const esc = (s) => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
          const isOpen = zip => /^\d{5}$/.test(zip) && openPrefixes.includes(zip.slice(0, 3));
          const input = 'mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5';

          // Lookup box takes any US, Canada or Europe code (letters, digits, space, dash, max 10).
          // The claim form is US-only, so its box takes 5 digits. Also covers pasted text.
          root.addEventListener('input', e => {
            if (e.target.id === 'zip') e.target.value = e.target.value.replace(/[^A-Za-z0-9 -]/g, '').slice(0, 10);
            if (e.target.id === 'cZip') e.target.value = e.target.value.replace(/\D/g, '').slice(0, 5);
          });

          // ---- Seat lookup: open area → claim form, anywhere else → waitlist ----
          $('#lookup').addEventListener('submit', e => { e.preventDefault(); show($('#zip').value.trim()); });

          function show(zip) {
            const out = $('#result');
            if (!zip) {
              out.innerHTML = `<p class="text-o-hot text-sm">Enter your zip or postal code.</p>`; return;
            }
            if (isOpen(zip)) {
              out.innerHTML = `
                <div class="font-o-display font-bold text-2xl">Founding seats are open in ${esc(zip)}.</div>
                <p class="text-o-muted text-sm mt-2">Be one of the first. Seats 1–5 in each zip pay 0%, seats 6–10 pay 25¢ and seats 11–15 pay 50¢ an order, for life. Jay confirms your seat and rate on the call.</p>
                <a href="#claim" id="claimBtn" class="cursor-pointer mt-5 block text-center rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Claim a founding seat</a>`;
              const z = $('#cZip'); if (z) z.value = zip;
              return;
            }
            const usZip = /^\d{5}$/.test(zip);
            out.innerHTML = `
              <div class="rounded-xl border border-dashed border-o-line p-5">
                <div class="font-o-display font-bold text-xl">${usZip ? `We're not in ${esc(zip)} yet` : `We're not there yet`}</div>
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

          // ---- Open books receipt ----
          const money = n => '$' + n.toFixed(2);
          function receipt() {
            const sub = +$('#orderAmt').value;
            $('#orderAmtOut').textContent = money(sub);
            const card = +(sub * 0.029 + 0.30).toFixed(2), tip = +(sub * 0.18).toFixed(2);
            const you = sub - card;
            $('#receipt').innerHTML = `
              <div class="flex justify-between"><span>Customer paid (food)</span><span>${money(sub)}</span></div>
              <div class="flex justify-between text-o-muted"><span>Card processing</span><span>−${money(card)}</span></div>
              <div class="flex justify-between text-o-muted"><span>${company} commission</span><span>${money(0)}</span></div>
              <div class="flex justify-between font-semibold text-base pt-1"><span>You keep</span><span class="text-o-good">${money(you)}</span></div>
              <div class="flex justify-between text-o-muted pt-2"><span>Customer pays ${company}</span><span>${money(1)}</span></div>
              <div class="flex justify-between text-o-muted"><span>Driver: delivery fee + tip</span><span>${money(4.99)} + ${money(tip)}</span></div>`;
            const bigApp = sub * 0.30;
            $('#compare').innerHTML = `<span>At 30% commission you'd keep</span><span>${money(sub - bigApp)}</span>`;
          }
          $('#orderAmt').addEventListener('input', receipt);

          // ---- Claim form: saved on the server (Udo.Leads.claim_seat/1) ----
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
                <div><label for="cPhone" class="text-sm font-semibold">Mobile number</label>
                  <input id="cPhone" type="tel" required class="${input}" placeholder="(202) 555-0147"></div>
                <div><label for="cZip" class="text-sm font-semibold">Restaurant zip code</label>
                  <input id="cZip" required inputmode="numeric" maxlength="5" class="${input} font-o-mono" placeholder="20003"></div>
                <div><label for="cMenu" class="text-sm font-semibold">Menu link <span class="font-normal text-o-muted">(optional)</span></label>
                  <input id="cMenu" type="url" maxlength="300" class="${input} font-o-mono text-sm" placeholder="https://www.doordash.com/store/..."></div>
                <p id="cErr" class="text-sm text-o-hot" hidden></p>
                <button class="cursor-pointer mt-2 rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Claim a founding seat</button>
              </form>`;
            const z = $('#zip').value.trim(); if (isOpen(z)) $('#cZip').value = z;
            $('#f0').addEventListener('submit', e => {
              e.preventDefault();
              const btn = e.target.querySelector('button'); btn.disabled = true;
              const data = { name: $('#cName').value, restaurant: $('#cRest').value, phone: $('#cPhone').value, zip: $('#cZip').value.trim(), menu_url: $('#cMenu').value.trim() };
              hook.pushEvent('claim_seat', data, reply => {
                btn.disabled = false;
                if (reply && reply.ok) { done(data.restaurant, reply.invite_url); }
                else { const er = $('#cErr'); er.textContent = (reply && reply.error) || 'Something went wrong.'; er.hidden = false; }
              });
            });
          }

          // After a saved claim: thanks + the invite link (its code comes from the server).
          function done(restaurant, inviteUrl) {
            $('#flow').innerHTML = `
              <h2 class="font-o-display font-bold text-2xl">Got it, ${esc(restaurant)}.</h2>
              <p class="text-o-muted mt-2">Jay usually calls within minutes and confirms your seat and rate on the call.</p>
              <div class="mt-6 rounded-xl bg-o-tint p-4">
                <div class="font-semibold">Invite an owner near you</div>
                <p class="text-sm text-o-muted mt-1">Bringing in 1 restaurant near you is one of the steps to lock your seat. Send them your link.</p>
                <div class="mt-3 flex gap-2">
                  <input id="shareLink" readonly value="${esc(inviteUrl)}" aria-label="Your invite link" class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-surface px-3 py-2 font-o-mono text-xs">
                  <button id="copyBtn" type="button" class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-4 text-sm font-semibold">Copy</button>
                </div>
              </div>`;
            $('#copyBtn').addEventListener('click', () => {
              const inp = $('#shareLink');
              const ok = () => { $('#copyBtn').textContent = 'Copied'; };
              try { navigator.clipboard.writeText(inp.value).then(ok, () => { inp.select(); }); } catch { inp.select(); }
            });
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

          receipt(); renderFlow();
        }
      }
    </script>
    """
  end
end
