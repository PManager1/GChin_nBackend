defmodule UdoWeb.OwnerLive do
  use UdoWeb, :live_view

  # Founding seats pitch for restaurant owners (copied from testPages/New/bigshift-owner-page.html).
  # Seat lookup, receipt slider and claim flow run in the browser (.OwnerPage hook) on sample data;
  # nothing is saved or sent. The company name comes from Udo.SiteVariables.
  # Page colors use "o-" prefixed Tailwind names (see app.css) so they don't clash with the site's.

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, cart_count: 0, current_address: nil, full_bleed: true, show_header: false, show_footer: true, talk_to_jay_kind: "restaurant", company: Udo.SiteVariables.company_name()), layout: {UdoWeb.Layouts, :app}}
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

    <div id="owner-page" data-company={@company} data-domain={UdoWeb.Endpoint.host()} phx-hook=".OwnerPage" phx-update="ignore">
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
                  <input id="zip" inputmode="numeric" maxlength="5" placeholder="Zip code, e.g. 20003" value="20003"
                    class="min-w-0 flex-1 rounded-full border border-o-line bg-o-bg px-4 py-3 font-o-mono tnum focus:outline-none focus:border-o-accent">
                  <button class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-5 font-semibold">Check</button>
                </div>
                <div class="flex flex-wrap gap-2 pt-1 text-sm" id="chips"></div>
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
              <a href="#claim" class="font-bold text-o-accentink underline underline-offset-4">Make the shift.</a>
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
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">01</span><div><div class="font-semibold">Claim your seat</div><div class="text-sm text-o-muted">We hold it for 48 hours while you sign up.</div></div></li>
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
              <div class="mt-4 text-sm">Scan to drive with {@company}. Referred by <strong>Ben's Pho House</strong>.</div>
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
                <span class="flex items-center gap-2 font-semibold"><span class="live-dot inline-block w-2 h-2 rounded-full bg-o-hot"></span><span id="claimHood">Capitol Hill</span></span>
                <span class="font-o-mono tnum" id="claimLeft">9 of 15 seats left</span>
              </div>
              <div class="px-5 sm:px-6 pt-5">
                <ol class="flex gap-2 text-xs font-o-mono" id="stepper"></ol>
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
          // ---- Sample data ----
          const HOODS = {
            '20003': { name: 'Capitol Hill', total: 15, liveAt: 10, joined: ["Ben's Pho House", 'Eastern Market Deli', 'Taqueria Barracas'] },
            '60614': { name: 'Lincoln Park, Chicago', total: 15, liveAt: 10, joined: ['Clark St Tacos', 'Halsted Noodle Bar', 'Armitage Pizza Co', 'Fullerton Falafel', 'Webster Wings', 'Lakeview Thai', 'Oz Park Deli', 'Southport Sushi'] },
            '11211': { name: 'Williamsburg, Brooklyn', total: 15, liveAt: 10, joined: ['Bedford Bagels'] }
          };
          const TIERS = [{ upTo: 5, label: '0%', long: '0% for life' }, { upTo: 10, label: '25¢', long: '25¢ an order for life' }, { upTo: 15, label: '50¢', long: '50¢ an order for life' }];
          const tierFor = seatNo => TIERS.find(t => seatNo <= t.upTo);
          const root = this.el;
          const $ = (s) => root.querySelector(s);
          const company = root.dataset.company;
          const domain = root.dataset.domain;
          const esc = (s) => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
          let current = '20003';
          let claim = { step: 0, name: '', restaurant: '', phone: '', heldUntil: null };

          // chips
          $('#chips').innerHTML = Object.entries(HOODS).map(([z, h]) =>
            `<button type="button" data-zip="${z}" class="cursor-pointer chip rounded-full border border-o-line bg-o-surface px-3 py-1 hover:border-o-accent hover:text-o-accentink">${h.name}</button>`).join('');
          root.querySelectorAll('.chip').forEach(b => b.addEventListener('click', () => { $('#zip').value = b.dataset.zip; show(b.dataset.zip); }));
          $('#lookup').addEventListener('submit', e => { e.preventDefault(); show($('#zip').value.trim()); });

          function seatGrid(h, mine) {
            const taken = h.joined.length;
            return `<div class="grid grid-cols-3 gap-3">${TIERS.map((t, g) => `<div>
              <div class="grid grid-cols-5 gap-1">${[0,1,2,3,4].map(k => { const i = g * 5 + k;
                const cls = i < taken ? 'taken' : (mine && i === taken ? 'mine' : 'open');
                return `<div class="seat ${cls}" title="${i < taken ? esc(h.joined[i]) : 'Open seat · ' + t.label}"></div>`; }).join('')}</div>
              <div class="font-o-mono text-[11px] text-o-muted mt-1.5 text-center">${t.label}</div></div>`).join('')}</div>`;
          }

          function show(zip) {
            const h = HOODS[zip];
            const out = $('#result');
            if (!/^\d{5}$/.test(zip)) {
              out.innerHTML = `<p class="text-o-hot text-sm">Enter a 5-digit zip code, like 20003.</p>`; return;
            }
            if (!h) {
              out.innerHTML = `
                <div class="rounded-xl border border-dashed border-o-line p-5">
                  <div class="font-o-display font-bold text-xl">Not open in ${esc(zip)} yet</div>
                  <p class="text-o-muted text-sm mt-2">Join the waitlist and you'll be first in line when founding seats open in your area. Waitlist restaurants get a 7-day head start.</p>
                  <form id="wait" class="mt-4 flex gap-2">
                    <label for="waitEmail" class="sr-only">Email</label>
                    <input id="waitEmail" type="email" required placeholder="you@restaurant.com" class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-bg px-3 py-2">
                    <button class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-4 font-semibold">Join waitlist</button>
                  </form>
                  <p id="waitMsg" class="text-sm text-o-accentink mt-2" hidden>You're on the list for ${esc(zip)}.</p>
                </div>`;
              $('#wait').addEventListener('submit', e => { e.preventDefault(); $('#waitMsg').hidden = false; e.target.hidden = true; });
              return;
            }
            current = zip;
            const taken = h.joined.length;
            const toLive = Math.max(0, h.liveAt - taken);
            if (taken >= h.total) {
              out.innerHTML = `<div class="font-o-display font-bold text-2xl">${esc(h.name)}</div>
                <p class="mt-3">All 15 founding seats are taken. New restaurants here pay never more than $1 an order.</p>`;
              return;
            }
            const tier = tierFor(taken + 1);
            const leftAtTier = tier.upTo - taken;
            const next = TIERS[TIERS.indexOf(tier) + 1];
            out.innerHTML = `
              <div class="flex items-baseline justify-between gap-3 flex-wrap">
                <div class="font-o-display font-bold text-2xl">${esc(h.name)}</div>
                <div class="text-sm text-o-muted font-o-mono">${esc(zip)}</div>
              </div>
              <div class="mt-3 flex items-end gap-3">
                <div class="font-o-display font-extrabold text-6xl leading-none tnum ${leftAtTier <= 2 ? 'text-o-hot' : 'text-o-accentink'}">${leftAtTier}</div>
                <div class="pb-1 text-sm leading-tight">seat${leftAtTier === 1 ? '' : 's'} left at <strong>${tier.label}</strong><br><span class="text-o-muted">Then ${next ? next.long : 'up to $1 an order'}</span></div>
              </div>
              <div class="mt-4">${seatGrid(h)}</div>
              <div class="mt-4 text-sm rounded-lg bg-o-tint px-3 py-2">
                ${toLive > 0 ? `<strong>${taken} of ${h.liveAt}</strong> restaurants joined. ${esc(h.name)} goes live when ${toLive} more sign up.`
                              : `<strong>${esc(h.name)} is live.</strong> ${taken} restaurants are taking orders.`}
              </div>
              <div class="mt-4">
                <div class="text-xs font-o-mono uppercase tracking-widest text-o-muted mb-2">Already joined</div>
                <div class="flex flex-wrap gap-1.5 text-sm">${h.joined.map(n => `<span class="rounded-full bg-o-bg border border-o-line px-2.5 py-0.5">${esc(n)}</span>`).join('')}</div>
              </div>
              <a href="#claim" id="claimBtn" class="cursor-pointer mt-5 block text-center rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Claim a ${tier.label} seat in ${esc(h.name)}</a>`;
            $('#claimBtn').addEventListener('click', () => { if (claim.step === 0) renderFlow(); });
            updateClaimHeader();
            if (claim.step === 0) renderFlow();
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

          // ---- Claim flow ----
          const STEPS = ['Hold seat', 'Menu', 'Drivers'];
          function updateClaimHeader() {
            const h = HOODS[current]; const left = h.total - h.joined.length - (claim.step > 0 ? 1 : 0);
            $('#claimHood').textContent = h.name;
            $('#claimLeft').textContent = `${left} of ${h.total} seats left`;
          }
          function stepper() {
            $('#stepper').innerHTML = STEPS.map((s, i) => {
              const on = i === Math.min(claim.step, 2), done = i < claim.step;
              return `<li class="flex-1 rounded-md px-2 py-1.5 text-center border ${on ? 'border-o-accent text-o-accentink' : done ? 'border-o-line bg-o-tint' : 'border-o-line text-o-muted'}">${done ? '✓ ' : ''}${s}</li>`;
            }).join('');
          }
          let timer;
          function holdBanner() {
            return `<div class="rounded-lg border border-o-hot/40 px-4 py-3 text-sm flex flex-wrap justify-between gap-2" style="border-color:var(--hot)">
              <span><strong>Seat held for ${esc(claim.restaurant)}.</strong> Finish setup to lock it in.</span>
              <span class="font-o-mono tnum text-o-hot" id="countdown"></span></div>`;
          }
          function tick() {
            const el = $('#countdown'); if (!el || !claim.heldUntil) return;
            const ms = Math.max(0, claim.heldUntil - Date.now());
            const h = Math.floor(ms / 36e5), m = Math.floor(ms % 36e5 / 6e4), s = Math.floor(ms % 6e4 / 1e3);
            el.textContent = `${h}h ${String(m).padStart(2,'0')}m ${String(s).padStart(2,'0')}s left`;
          }
          function renderFlow() {
            stepper(); updateClaimHeader();
            const h = HOODS[current];
            const f = $('#flow');
            if (claim.step === 0) {
              f.innerHTML = `
                <h2 class="font-o-display font-bold text-2xl">Hold your seat in ${esc(h.name)}</h2>
                <p class="text-o-muted text-sm mt-1">Takes 30 seconds. We hold it for 48 hours while you finish setup.</p>
                <form id="f0" class="mt-5 grid gap-3">
                  <div><label for="cName" class="text-sm font-semibold">Your name</label>
                    <input id="cName" required class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" placeholder="Ben Nguyen"></div>
                  <div><label for="cRest" class="text-sm font-semibold">Restaurant name</label>
                    <input id="cRest" required class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" placeholder="Ben's Pho House"></div>
                  <div><label for="cPhone" class="text-sm font-semibold">Mobile number</label>
                    <input id="cPhone" type="tel" required class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" placeholder="(202) 555-0147"></div>
                  <button class="cursor-pointer mt-2 rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Hold my seat</button>
                </form>`;
              $('#f0').addEventListener('submit', e => {
                e.preventDefault();
                claim = { step: 1, name: $('#cName').value, restaurant: $('#cRest').value, phone: $('#cPhone').value, heldUntil: Date.now() + 48 * 36e5 };
                renderFlow();
              });
            } else if (claim.step === 1) {
              f.innerHTML = holdBanner() + `
                <div class="mt-5">${seatGrid(h, true)}</div>
                <p class="text-xs text-o-muted mt-2">Your seat is the highlighted one.</p>
                <h2 class="font-o-display font-bold text-2xl mt-6">Add your menu</h2>
                <p class="text-o-muted text-sm mt-1">Paste a link to your menu or your DoorDash / Uber Eats page. We import it in about a minute.</p>
                <form id="f1" class="mt-4 grid gap-3">
                  <label for="cMenu" class="sr-only">Menu link</label>
                  <input id="cMenu" required type="url" class="w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono text-sm" placeholder="https://www.doordash.com/store/...">
                  <button class="cursor-pointer rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Import menu</button>
                </form>`;
              $('#f1').addEventListener('submit', e => { e.preventDefault(); claim.step = 2; renderFlow(); });
            } else {
              const link = `${domain}/join/${h.name.toLowerCase().replace(/\s+/g,'-')}?ref=${claim.restaurant.toLowerCase().replace(/[^a-z0-9]+/g,'-')}`;
              const toLive = Math.max(0, h.liveAt - h.joined.length - 1);
              f.innerHTML = holdBanner() + `
                <h2 class="font-o-display font-bold text-2xl mt-6">Earn your seat in 30 days</h2>
                <div class="mt-4 grid gap-3">
                  ${[['Menu live', 1, 1], ['Active drivers', 0, 5], ['Restaurants you brought in', 0, 1], ['First deliveries', 0, 10]].map(([l, d, n]) => `
                  <div><div class="flex justify-between text-sm"><span>${l}</span><span class="font-o-mono tnum">${d} of ${n}</span></div>
                  <div class="h-2 rounded-full bg-o-tint mt-1.5 overflow-hidden"><div class="h-full bg-o-accent rounded-full" style="width:${Math.max(4, d / n * 100)}%"></div></div></div>`).join('')}
                </div>
                <p class="text-sm text-o-muted mt-3">Your counter card with QR code is on its way by text to ${esc(claim.phone)}. Print it and set it by the register.</p>
                <div class="mt-6 rounded-xl bg-o-tint p-4">
                  <div class="font-semibold">${toLive > 0 ? `${esc(h.name)} goes live with ${toLive} more restaurants.` : `${esc(h.name)} has enough restaurants to go live.`}</div>
                  <p class="text-sm text-o-muted mt-1">Send this to an owner near you. One restaurant locks your seat. Five makes you zone leader.</p>
                  <div class="mt-3 flex gap-2">
                    <input id="shareLink" readonly value="${esc(link)}" class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-surface px-3 py-2 font-o-mono text-xs">
                    <button id="copyBtn" class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-4 text-sm font-semibold">Copy</button>
                  </div>
                </div>`;
              $('#copyBtn').addEventListener('click', () => {
                const inp = $('#shareLink');
                const done = () => { $('#copyBtn').textContent = 'Copied'; };
                try { navigator.clipboard.writeText(inp.value).then(done, () => { inp.select(); }); } catch { inp.select(); }
              });
            }
            clearInterval(timer); if (claim.heldUntil) { tick(); timer = setInterval(tick, 1000); }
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

          this.stopTimer = () => clearInterval(timer);

          show('20003'); receipt(); renderFlow();
        },
        destroyed() {
          this.stopTimer && this.stopTimer();
        }
      }
    </script>
    """
  end
end
