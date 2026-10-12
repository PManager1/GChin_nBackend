defmodule UdoWeb.OwnerLive do
  use UdoWeb, :live_view

  # Founding seats pitch for restaurant owners (copied from testPages/u-do-founding-seats.html).
  # Page colors use "o-" prefixed Tailwind names (see app.css) so they don't clash with the site's.

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, cart_count: 0, current_address: nil, full_bleed: true, talk_to_jay_kind: "restaurant"), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600&family=JetBrains+Mono:wght@400;600&display=swap" />
    <style>
    #owner-page {
      --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
      --accent: #1E6E47; --accent-fg: #FFFFFF; --hot: #D9482B; --paper: #FBFAF4; --tint: #E3EEE6;
    }
    [data-theme="dark"] #owner-page {
      --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
      --accent: #4CC08A; --accent-fg: #0C1510; --hot: #FF7A5C; --paper: #1D2821; --tint: #1F3328; color-scheme: dark;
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
    #owner-page .seat.mine { background: var(--hot); }
    #owner-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
    @keyframes pulse-dot { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
    #owner-page .live-dot { animation: pulse-dot 1.6s ease-in-out infinite; }
    @media (prefers-reduced-motion: reduce) { #owner-page .live-dot { animation: none; } }
    </style>

    <div id="owner-page" phx-hook=".OwnerPage" phx-update="ignore">
    <div class="px-4 sm:px-6">
      <!-- Nav -->
      <header class="max-w-6xl mx-auto flex items-center justify-between py-5">
        <a href="#top" class="font-o-display font-extrabold text-2xl tracking-tight">BigShift</a>
        <nav class="flex items-center gap-5 text-sm">
          <a href="#books" class="hidden sm:inline text-o-muted hover:text-o-ink">How the money splits</a>
          <a href="#promises" class="hidden sm:inline text-o-muted hover:text-o-ink">Our promises</a>
          <a href="#claim" class="rounded-full bg-o-ink text-o-bg px-4 py-2 font-semibold">Claim a seat</a>
        </nav>
      </header>

      <main id="top" class="max-w-6xl mx-auto">
        <div class="text-xs font-o-mono uppercase tracking-widest text-o-muted border border-dashed border-o-line rounded px-3 py-2 mb-6">Mockup · seat counts and restaurant names below are sample data</div>

        <!-- Hero -->
        <section class="grid lg:grid-cols-[1.1fr_1fr] gap-10 items-start pb-16">
          <div class="min-w-0 pt-2">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-4">Founding restaurants · Washington, DC</p>
            <h1 class="font-o-display font-extrabold text-[2.6rem] sm:text-6xl leading-[1.02] tracking-tight">Keep what you cook.<br><span class="text-o-accent">$1 an order.</span> Not 30%.</h1>
            <p class="mt-6 text-lg text-o-muted max-w-xl">U-DO is delivery built for independent restaurants. The first 15 restaurants in each neighborhood become Founding Members: <strong class="text-o-ink">$0 per order for 12 months</strong>, then <strong class="text-o-ink">50¢ per order, locked for life</strong> in your contract.</p>
            <div class="mt-8 grid grid-cols-3 gap-3 max-w-lg">
              <div class="rounded-lg border border-o-line bg-o-surface p-3">
                <div class="text-xs text-o-muted">Big apps</div>
                <div class="font-o-display font-bold text-2xl tnum mt-1">15–30%</div>
              </div>
              <div class="rounded-lg border border-o-line bg-o-surface p-3">
                <div class="text-xs text-o-muted">U-DO standard</div>
                <div class="font-o-display font-bold text-2xl tnum mt-1">$1</div>
              </div>
              <div class="rounded-lg bg-o-accent text-o-accentfg p-3">
                <div class="text-xs opacity-80">Founding Member</div>
                <div class="font-o-display font-bold text-2xl tnum mt-1">50¢</div>
              </div>
            </div>
          </div>

          <!-- Seat lookup -->
          <div class="min-w-0 rounded-2xl bg-o-surface border border-o-line shadow-[0_18px_40px_-24px_rgba(0,0,0,.35)] p-5 sm:p-6" aria-live="polite">
            <form id="lookup" class="flex flex-col gap-2">
              <label for="zip" class="font-semibold">Check founding seats near you</label>
              <div class="flex gap-2">
                <input id="zip" inputmode="numeric" maxlength="5" placeholder="Zip code, e.g. 20003" value="20003"
                  class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-bg px-3 py-3 font-o-mono tnum focus:outline-none focus:border-o-accent">
                <button class="rounded-lg bg-o-ink text-o-bg px-4 font-semibold">Check</button>
              </div>
              <div class="flex flex-wrap gap-2 pt-1 text-sm" id="chips"></div>
            </form>
            <div id="result" class="mt-5"></div>
          </div>
        </section>

        <!-- Open books -->
        <section id="books" class="grid md:grid-cols-[1fr_1.1fr] gap-10 items-center py-14 border-t border-o-line">
          <div class="min-w-0">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">Open books</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">Every order shows exactly where the money went.</h2>
            <p class="mt-4 text-o-muted max-w-lg">No hidden menu markups, no "marketing fees." You see this split on every single order in your dashboard. Move the slider to try your own order size.</p>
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

        <!-- Founding deal timeline -->
        <section class="py-14 border-t border-o-line">
          <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">The founding deal</p>
          <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">Fifteen seats per neighborhood. When they're gone, everyone else pays the standard $1.</h2>
          <ol class="mt-8 grid sm:grid-cols-3 gap-4">
            <li class="rounded-xl border border-o-line bg-o-surface p-5">
              <div class="font-o-mono text-xs text-o-muted">Months 1–12</div>
              <div class="font-o-display font-bold text-3xl mt-2 tnum">$0 / order</div>
              <p class="text-sm text-o-muted mt-2">You pay nothing per order for your first year.</p>
            </li>
            <li class="rounded-xl border border-o-line bg-o-surface p-5">
              <div class="font-o-mono text-xs text-o-muted">Month 13 onward</div>
              <div class="font-o-display font-bold text-3xl mt-2 tnum">50¢ / order</div>
              <p class="text-sm text-o-muted mt-2">Half the standard fee, written into your contract for life.</p>
            </li>
            <li class="rounded-xl border border-o-line bg-o-surface p-5">
              <div class="font-o-mono text-xs text-o-muted">Bring a neighbor</div>
              <div class="font-o-display font-bold text-3xl mt-2 tnum">+3 months free</div>
              <p class="text-sm text-o-muted mt-2">For every restaurant you refer that goes live.</p>
            </li>
          </ol>
        </section>

        <!-- Promises -->
        <section id="promises" class="py-14 border-t border-o-line">
          <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">Promises in writing</p>
          <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">You don't have to trust us. It's in the contract.</h2>
          <div class="mt-8 grid sm:grid-cols-2 gap-x-10 gap-y-6 max-w-4xl">
            <div><h3 class="font-semibold text-lg">Your fee can't go up</h3><p class="text-o-muted mt-1">The 50¢ founding rate is part of your signed agreement, not a promo on a website.</p></div>
            <div><h3 class="font-semibold text-lg">Founders vote on fee changes</h3><p class="text-o-muted mt-1">Any increase to the standard fee needs approval from the founding restaurants.</p></div>
            <div><h3 class="font-semibold text-lg">Your customers are yours</h3><p class="text-o-muted mt-1">You get every customer's name and contact. Leave anytime and take them with you.</p></div>
            <div><h3 class="font-semibold text-lg">No lock-in</h3><p class="text-o-muted mt-1">No exclusivity, no cancellation fee. Keep DoorDash and Uber Eats running while you try us.</p></div>
          </div>
          <p class="text-xs text-o-muted mt-6 font-o-mono">Draft terms · final wording pending legal review</p>
        </section>

        <!-- Driver crew -->
        <section class="grid md:grid-cols-[1.1fr_1fr] gap-10 items-center py-14 border-t border-o-line">
          <div class="min-w-0">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">Build your delivery crew</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">The drivers already stand at your counter. Recruit five.</h2>
            <p class="mt-4 text-o-muted max-w-lg">We send you a counter card with your own QR code. When a DoorDash or Uber Eats driver is waiting on an order, point to it. Drivers you recruit get first pick of your orders, so your food goes out with people who know your kitchen.</p>
            <ul class="mt-5 flex flex-col gap-2 text-sm">
              <li class="flex gap-3"><span class="font-o-mono text-o-accent">→</span>5 active drivers unlocks your founding seat</li>
              <li class="flex gap-3"><span class="font-o-mono text-o-accent">→</span>+1 free month for each extra driver who stays active</li>
              <li class="flex gap-3"><span class="font-o-mono text-o-accent">→</span>Drivers keep 100% of tips and earn a $20 bonus after 10 deliveries</li>
            </ul>
          </div>
          <!-- Counter card preview -->
          <div class="justify-self-center w-full max-w-xs rounded-2xl bg-o-ink text-o-bg p-6 text-center">
            <div class="font-o-mono text-[11px] uppercase tracking-[0.2em] opacity-70">Drivers · read this</div>
            <div class="font-o-display font-extrabold text-2xl leading-tight mt-2">Earn more on our orders.</div>
            <div class="mx-auto mt-5 w-36 h-36 rounded-lg bg-o-bg p-2" aria-label="Sample QR code">
              <canvas id="qr" width="132" height="132" class="w-full h-full"></canvas>
            </div>
            <div class="mt-4 text-sm">Scan to join <strong>Ben's Pho House</strong>'s delivery crew</div>
            <div class="font-o-mono text-[11px] opacity-70 mt-1">Keep 100% of tips · paid weekly</div>
          </div>
        </section>

        <!-- Jay -->
        <section class="py-14 border-t border-o-line">
          <div class="max-w-2xl">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">Who's behind this</p>
            <p class="font-o-display text-2xl sm:text-3xl leading-snug font-medium">"I'm Jay. I'm one guy in DC with no investors telling me to raise your fees. I built U-DO because taking 30% from a restaurant that's already working on thin margins is wrong, and drivers burning their own gas deserve better pay."</p>
            <p class="mt-4 text-o-muted">Jay, founder of U-DO</p>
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

      <footer class="max-w-6xl mx-auto py-10 text-sm text-o-muted border-t border-o-line flex flex-wrap justify-between gap-3">
        <span class="font-o-display font-bold text-o-ink">U-DO</span>
        <span>Fair delivery for DC restaurants and drivers</span>
      </footer>
    </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".OwnerPage">
      export default {
        mounted() {
          // ---- Sample data ----
          const HOODS = {
            '20003': { name: 'Capitol Hill', total: 15, liveAt: 10, joined: ["Ben's Pho House", 'Eastern Market Deli', 'Taqueria Barracas', 'Pennsylvania Ave Pizza', 'Hill Curry House', 'Rose Bakery'] },
            '20001': { name: 'Chinatown', total: 15, liveAt: 10, joined: ['Golden Dragon Noodle', 'Wok & Roll 7th St', 'Ming Garden', 'Mount Vernon Gyro', 'Shaw Sandwich Co', 'Dumpling Lab', 'Kogi Box', 'Pho 14', 'Little Saigon Kitchen', 'Spice Route', 'Jerk & Co'] },
            '20002': { name: 'H Street NE', total: 15, liveAt: 10, joined: ['Atlas Arepas', 'H St Wings'] }
          };
          const root = this.el;
          const $ = (s) => root.querySelector(s);
          const esc = (s) => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
          let current = '20003';
          let claim = { step: 0, name: '', restaurant: '', phone: '', heldUntil: null };

          // chips
          $('#chips').innerHTML = Object.entries(HOODS).map(([z, h]) =>
            `<button type="button" data-zip="${z}" class="chip rounded-full border border-o-line px-3 py-1 hover:border-o-accent">${h.name}</button>`).join('');
          root.querySelectorAll('.chip').forEach(b => b.addEventListener('click', () => { $('#zip').value = b.dataset.zip; show(b.dataset.zip); }));
          $('#lookup').addEventListener('submit', e => { e.preventDefault(); show($('#zip').value.trim()); });

          function seatGrid(h, mine) {
            const taken = h.joined.length;
            return Array.from({ length: h.total }, (_, i) => {
              const cls = i < taken ? 'taken' : (mine && i === taken ? 'mine' : 'open');
              return `<div class="seat ${cls}" title="${i < taken ? esc(h.joined[i]) : 'Open seat'}"></div>`;
            }).join('');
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
                    <button class="rounded-lg bg-o-accent text-o-accentfg px-4 font-semibold">Join waitlist</button>
                  </form>
                  <p id="waitMsg" class="text-sm text-o-accent mt-2" hidden>You're on the list for ${esc(zip)}.</p>
                </div>`;
              $('#wait').addEventListener('submit', e => { e.preventDefault(); $('#waitMsg').hidden = false; e.target.hidden = true; });
              return;
            }
            current = zip;
            const left = h.total - h.joined.length;
            const toLive = Math.max(0, h.liveAt - h.joined.length);
            out.innerHTML = `
              <div class="flex items-baseline justify-between gap-3 flex-wrap">
                <div class="font-o-display font-bold text-2xl">${esc(h.name)}</div>
                <div class="text-sm text-o-muted font-o-mono">${esc(zip)}</div>
              </div>
              <div class="mt-3 flex items-end gap-3">
                <div class="font-o-display font-extrabold text-6xl leading-none tnum ${left <= 5 ? 'text-o-hot' : 'text-o-accent'}">${left}</div>
                <div class="pb-1 text-sm leading-tight">founding seats left<br><span class="text-o-muted">of ${h.total}</span></div>
              </div>
              <div class="grid grid-cols-[repeat(15,minmax(0,1fr))] gap-1 mt-4">${seatGrid(h)}</div>
              <div class="mt-4 text-sm rounded-lg bg-o-tint px-3 py-2">
                ${toLive > 0 ? `<strong>${h.joined.length} of ${h.liveAt}</strong> restaurants joined. ${esc(h.name)} goes live when ${toLive} more sign up.`
                              : `<strong>${esc(h.name)} is live.</strong> ${h.joined.length} restaurants are taking orders.`}
              </div>
              <div class="mt-4">
                <div class="text-xs font-o-mono uppercase tracking-widest text-o-muted mb-2">Already joined</div>
                <div class="flex flex-wrap gap-1.5 text-sm">${h.joined.map(n => `<span class="rounded-full bg-o-bg border border-o-line px-2.5 py-0.5">${esc(n)}</span>`).join('')}</div>
              </div>
              <a href="#claim" id="claimBtn" class="mt-5 block text-center rounded-lg bg-o-accent text-o-accentfg font-semibold py-3">Claim 1 of ${left} seats in ${esc(h.name)}</a>`;
            $('#claimBtn').addEventListener('click', () => { if (claim.step === 0) renderFlow(); });
            updateClaimHeader();
            if (claim.step === 0) renderFlow();
          }

          // ---- Open books receipt ----
          const money = n => '$' + n.toFixed(2);
          function receipt() {
            const sub = +$('#orderAmt').value;
            $('#orderAmtOut').textContent = money(sub);
            const fee = 0.5, card = +(sub * 0.029 + 0.30).toFixed(2), tip = +(sub * 0.18).toFixed(2);
            const you = sub - fee - card;
            $('#receipt').innerHTML = `
              <div class="flex justify-between"><span>Customer paid (food)</span><span>${money(sub)}</span></div>
              <div class="flex justify-between text-o-muted"><span>Card processing</span><span>−${money(card)}</span></div>
              <div class="flex justify-between text-o-muted"><span>U-DO fee (founding)</span><span>−${money(fee)}</span></div>
              <div class="flex justify-between font-semibold text-base pt-1"><span>You keep</span><span class="text-o-accent">${money(you)}</span></div>
              <div class="flex justify-between text-o-muted pt-2"><span>Driver: delivery pay + 100% of tip</span><span>${money(7.8)} + ${money(tip)}</span></div>`;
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
              return `<li class="flex-1 rounded-md px-2 py-1.5 text-center border ${on ? 'border-o-accent text-o-accent' : done ? 'border-o-line bg-o-tint' : 'border-o-line text-o-muted'}">${done ? '✓ ' : ''}${s}</li>`;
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
                  <button class="mt-2 rounded-lg bg-o-accent text-o-accentfg font-semibold py-3">Hold my seat</button>
                </form>`;
              $('#f0').addEventListener('submit', e => {
                e.preventDefault();
                claim = { step: 1, name: $('#cName').value, restaurant: $('#cRest').value, phone: $('#cPhone').value, heldUntil: Date.now() + 48 * 36e5 };
                renderFlow();
              });
            } else if (claim.step === 1) {
              f.innerHTML = holdBanner() + `
                <div class="grid grid-cols-[repeat(15,minmax(0,1fr))] gap-1 mt-5">${seatGrid(h, true)}</div>
                <p class="text-xs text-o-muted mt-2">Your seat is the orange one.</p>
                <h2 class="font-o-display font-bold text-2xl mt-6">Add your menu</h2>
                <p class="text-o-muted text-sm mt-1">Paste a link to your menu or your DoorDash / Uber Eats page. We import it in about a minute.</p>
                <form id="f1" class="mt-4 grid gap-3">
                  <label for="cMenu" class="sr-only">Menu link</label>
                  <input id="cMenu" required type="url" class="w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono text-sm" placeholder="https://www.doordash.com/store/...">
                  <button class="rounded-lg bg-o-accent text-o-accentfg font-semibold py-3">Import menu</button>
                </form>`;
              $('#f1').addEventListener('submit', e => { e.preventDefault(); claim.step = 2; renderFlow(); });
            } else {
              const link = `udo.app/join/${h.name.toLowerCase().replace(/\s+/g,'-')}?ref=${claim.restaurant.toLowerCase().replace(/[^a-z0-9]+/g,'-')}`;
              const toLive = Math.max(0, h.liveAt - h.joined.length - 1);
              f.innerHTML = holdBanner() + `
                <h2 class="font-o-display font-bold text-2xl mt-6">Recruit 5 drivers to lock your seat</h2>
                <div class="mt-4">
                  <div class="flex justify-between text-sm"><span>Drivers recruited</span><span class="font-o-mono tnum">0 of 5</span></div>
                  <div class="h-2.5 rounded-full bg-o-tint mt-2 overflow-hidden"><div class="h-full bg-o-accent rounded-full" style="width:4%"></div></div>
                </div>
                <p class="text-sm text-o-muted mt-3">Your counter card with QR code is on its way by text to ${esc(claim.phone)}. Print it and set it by the register.</p>
                <div class="mt-6 rounded-xl bg-o-tint p-4">
                  <div class="font-semibold">${toLive > 0 ? `${esc(h.name)} goes live with ${toLive} more restaurants.` : `${esc(h.name)} has enough restaurants to go live.`}</div>
                  <p class="text-sm text-o-muted mt-1">Send this to owners you know. Each one who joins gives you 3 more free months.</p>
                  <div class="mt-3 flex gap-2">
                    <input id="shareLink" readonly value="${esc(link)}" class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-surface px-3 py-2 font-o-mono text-xs">
                    <button id="copyBtn" class="rounded-lg bg-o-ink text-o-bg px-4 text-sm font-semibold">Copy</button>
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
          (function qr() {
            const c = $('#qr'), x = c.getContext('2d'), n = 25, s = c.width / n;
            const ink = getComputedStyle(root).getPropertyValue('--ink').trim() || '#15211B';
            let seed = 7; const rnd = () => (seed = (seed * 9301 + 49297) % 233280) / 233280;
            x.fillStyle = ink;
            const finder = (cx, cy) => { x.fillRect(cx*s, cy*s, 7*s, 7*s); x.clearRect((cx+1)*s, (cy+1)*s, 5*s, 5*s); x.fillRect((cx+2)*s, (cy+2)*s, 3*s, 3*s); };
            for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
              const inF = (i < 8 && j < 8) || (i > n-9 && j < 8) || (i < 8 && j > n-9);
              if (!inF && rnd() > 0.52) x.fillRect(i*s, j*s, s, s);
            }
            finder(0,0); finder(n-7,0); finder(0,n-7);
          })();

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
