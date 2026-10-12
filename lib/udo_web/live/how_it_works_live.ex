defmodule UdoWeb.HowItWorksLive do
  use UdoWeb, :live_view

  # /howworks — how it works for restaurant owners. Design copied from testPages/how-it-works.html
  # (same way as OwnerLive). The fee calculator, invite button and sample QR run in the browser
  # (.HowPage hook); nothing is saved or sent. The company name comes from Udo.SiteVariables.
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #how-page.

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "How it works",
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       company: Udo.SiteVariables.company_name()
     ), layout: {UdoWeb.Layouts, :app}}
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
      #how-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --hot: #D9482B; --paper: #FBFAF4; --tint: #E3EEE6;
        --shadow: rgba(21,33,27,.14);
      }
      [data-theme="dark"] #how-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --hot: #FF7A5C; --paper: #1D2821; --tint: #1F3328;
        --shadow: rgba(0,0,0,.45); color-scheme: dark;
      }
      #how-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #how-page h1, #how-page h2, #how-page h3 { text-wrap: balance; }
      #how-page .tnum { font-variant-numeric: tabular-nums; }
      #how-page .ticket { background: var(--paper); border: 1px solid var(--line); box-shadow: 0 30px 60px -40px var(--shadow);
        -webkit-mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x;
                mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x; }
      #how-page .perf { border-top: 2px dashed var(--line); }
      #how-page .num { width: 100%; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; padding: .35rem 0; color: var(--ink);
        font-family: "Bricolage Grotesque", ui-sans-serif, system-ui, sans-serif; font-weight: 700; font-size: 2rem; font-variant-numeric: tabular-nums; border-radius: 0; box-shadow: none; }
      #how-page .num:focus { outline: none; border-bottom-color: var(--accent); }
      #how-page .seg[aria-pressed="true"] { background: var(--ink); color: var(--bg); }
      #how-page input[type=range] { accent-color: var(--accent); }
      #how-page .tbd { display: inline-block; border: 1px dashed var(--hot); color: var(--hot); border-radius: 999px; padding: 0 .5rem; font-family: "JetBrains Mono", ui-monospace, monospace; font-size: 11px; letter-spacing: .04em; vertical-align: middle; white-space: nowrap; }
      #how-page details > summary { list-style: none; cursor: pointer; }
      #how-page details > summary::-webkit-details-marker { display: none; }
      #how-page details[open] .plus { transform: rotate(45deg); }
      #how-page .plus { transition: transform .2s; }
      #how-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @media (prefers-reduced-motion: reduce) { #how-page .plus { transition: none; } }
    </style>

    <div id="how-page" phx-hook=".HowPage" phx-update="ignore">
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto flex items-center justify-between py-6">
          <a href="#top" class="font-o-display font-extrabold text-2xl tracking-tight">{@company}</a>
          <nav class="flex items-center gap-5 text-sm">
            <a href="#calc" class="hidden sm:inline text-o-muted hover:text-o-ink">Calculator</a>
            <a href="#faq" class="hidden sm:inline text-o-muted hover:text-o-ink">Questions</a>
            <.link
              navigate={~p"/owner"}
              class="rounded-full bg-o-accent text-o-accentfg px-4 py-2 font-semibold"
            >Check founding seats</.link>
          </nav>
        </header>

        <main id="top" class="max-w-5xl mx-auto">
          <!-- Hero -->
          <section class="pt-10 sm:pt-16 pb-12">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-5">
              How it works · for restaurant owners
            </p>
            <h1 class="font-o-display font-extrabold text-5xl sm:text-7xl leading-[1] tracking-tight max-w-3xl">
              You cook.<br />We deliver.<br /><span class="text-o-accent">You pay $1.</span>
            </h1>
            <p class="mt-6 text-lg text-o-muted max-w-xl">
              The big apps take up to 30% of every order. For most restaurants, that's more than their entire profit on the meal. {@company} charges a flat fee instead.
            </p>

            <!-- Deal in one box -->
            <div class="mt-10 rounded-2xl border border-o-line bg-o-surface grid sm:grid-cols-2 lg:grid-cols-5 divide-y sm:divide-y-0 lg:divide-x divide-o-line">
              <div
                :for={
                  {big, text} <- [
                    {"$1", "per order, never more. In your contract."},
                    {"We", "handle all card payments and send you the money."},
                    {"You", "No hidden fees, no menu markups, no ads you’re forced to buy.."},
                    {"No", "lock-in. Keep your other apps. Leave anytime."},
                    {"Fair", "You cover mistakes from your kitchen. That's the deal."}
                  ]
                }
                class="p-5"
              >
                <div class="font-o-display font-bold text-2xl tnum">{big}</div>
                <div class="text-sm text-o-muted mt-1">{text}</div>
              </div>
            </div>
          </section>

          <!-- Calculator -->
          <section id="calc" class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
              Do the math
            </p>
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
                        class="seg rounded-full px-3 py-1"
                        data-per="day"
                        aria-pressed="true"
                      >per day</button>
                      <button
                        type="button"
                        class="seg rounded-full px-3 py-1"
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
                    <span class="font-o-display font-bold text-2xl text-o-muted">$</span>
                    <input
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
                    <label for="cRate" class="text-sm font-semibold">What your app charges you</label>
                    <span class="font-o-display font-bold text-2xl tnum" id="cRateOut">30%</span>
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
                <label class="flex items-center gap-3 text-sm">
                  <input
                    id="cFounding"
                    type="checkbox"
                    class="w-4 h-4"
                    style="accent-color: var(--accent)"
                  />
                  <span>I'm a founding restaurant
                  <span class="text-o-muted">(half the normal fee)</span></span>
                </label>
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
                    <span>{@company} fee</span><span id="rFee"></span>
                  </div>
                  <div class="flex justify-between gap-3 text-o-muted">
                    <span>Card processing (2.9% + 30¢)</span><span id="rCard"></span>
                  </div>
                </div>
                <div class="perf my-5"></div>
                <div
                  class="text-sm text-o-muted"
                  style="font-family: Figtree, ui-sans-serif, system-ui, sans-serif"
                >
                  Money you lose to the big app, and keep with {@company}
                </div>
                <div class="grid grid-cols-2 gap-4 mt-3">
                  <div>
                    <div class="text-xs text-o-muted">Per month</div>
                    <div class="font-o-display font-extrabold text-4xl text-o-accent tnum" id="rMonth">
                    </div>
                  </div>
                  <div>
                    <div class="text-xs text-o-muted">Per year ( Jay, add below for next 5yrs) </div>
                    <div class="font-o-display font-extrabold text-4xl text-o-accent tnum" id="rYear">
                    </div>
                  </div>
                </div>
                <div class="perf my-5"></div>
                <p
                  class="text-sm"
                  style="font-family: Figtree, ui-sans-serif, system-ui, sans-serif"
                  id="rBad"
                >
                </p>
              </div>
            </div>
            <p class="text-xs text-o-muted mt-4 max-w-2xl">
              Estimate only. Big app rates depend on your plan, and some plans include card processing in their fee. A month here is 365 ÷ 12 days.
            </p>
          </section>

          <!-- How an order works -->
          <section class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
              How an order works
            </p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
              Six steps, start to finish.
            </h2>
            <ol class="mt-8 grid sm:grid-cols-2 lg:grid-cols-3 gap-x-10 gap-y-8">
              <li>
                <div class="font-o-mono text-xs text-o-muted">01</div>
                <h3 class="font-semibold text-lg mt-1">Sign up</h3>
                <p class="text-o-muted mt-1">
                  Paste your DoorDash or Uber Eats link. We import your menu in about a minute.

                    Jay fix. - Tell them this plan requires and works best if you add other restaurants also on board and get them to join you to get more drivers.
                    Jay fix. -You  will work direclty with the founder bla bla bla
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">02</div>
                <h3 class="font-semibold text-lg mt-1">A customer orders</h3>
                <p class="text-o-muted mt-1">
                  The order shows up on your phone or tablet with a sound alert.
                  <span class="tbd">To be decided: app or tablet</span>
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">03</div>
                <h3 class="font-semibold text-lg mt-1">You accept and cook</h3>
                <p class="text-o-muted mt-1">
                  You set the prep time. Busy? Pause orders with one tap.
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">04</div>
                <h3 class="font-semibold text-lg mt-1">A driver picks it up</h3>
                <p class="text-o-muted mt-1">Drivers you recruited see your orders first.</p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">05</div>
                <h3 class="font-semibold text-lg mt-1">The customer gets it</h3>
                <p class="text-o-muted mt-1">They track the driver live on a map.</p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">06</div>
                <h3 class="font-semibold text-lg mt-1">You get paid</h3>
                <p class="text-o-muted mt-1">
                  Money goes to your bank account.
                  <span class="tbd">To be decided: weekly or daily</span>
                </p>
              </li>
            </ol>
          </section>

          <!-- Payments -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.3fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                Payments
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                We handle the money. You handle the food.
              </h2>
            </div>
            <ul class="grid gap-5 text-[17px]">
              <li>
                <span class="font-semibold">Customers pay {@company} by card.</span>
                <span class="text-o-muted">No card machine, no extra setup for you.</span>
              </li>
              <li>
                <span class="font-semibold">We send you the rest.</span>
                <span class="text-o-muted">We take out the $1 fee and the card processing cost, then pay you.</span>
              </li>
              <li>
                <span class="font-semibold">Every order on one statement.</span>
                <span class="text-o-muted">What the customer paid, what came out, and what you got.</span>
              </li>
              <li>
                <span class="font-semibold">Tips go to the driver.</span>
                <span class="text-o-muted">All of it.</span>
              </li>
              <li>
                <span class="font-semibold">Refunds and bank disputes.</span>
                <span class="tbd">To be decided: who pays</span>
              </li>
              <li>
                <span class="font-semibold">Sales tax.</span>
                <span class="tbd">To be decided: who collects it</span>
              </li>
            </ul>
          </section>

          <!-- When something goes wrong -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.3fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                When something goes wrong
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                Straight answers, no fine print.
              </h2>
            </div>
            <div class="grid gap-6">
              <div>
                <h3 class="font-semibold text-lg">Wrong or cold food from your kitchen</h3>
                <p class="text-o-muted mt-1">
                  You cover it. That's how we keep your fee at $1 instead of 30%.
                </p>
              </div>
              <div>
                <h3 class="font-semibold text-lg">Late or damaged on the way</h3>
                <p class="text-o-muted mt-1">
                  <span class="tbd">To be decided: who pays when the driver causes it</span>
                </p>
              </div>
              <div class="rounded-2xl bg-o-tint p-5">
                <h3 class="font-semibold">Why it's still worth it</h3>
                <%!-- Fixed example: 100 orders × $30. 30% app = $900, us = $100, one $30 mistake → $770 saved. --%>
                <p class="mt-1 text-[15px]">
                  Say you do 100 orders a month at $30 each. A 30% app takes about <strong>$900</strong>. {@company} takes <strong>$100</strong>. Even if one order goes wrong and you cover the full $30, you still save about
                  <strong class="text-o-accent">$770</strong>
                  that month.
                </p>
              </div>
            </div>
          </section>

          <!-- Together -->
          <section class="py-14 border-t border-o-line">
            <div class="rounded-3xl bg-o-ink text-o-bg px-6 sm:px-12 py-12 grid lg:grid-cols-[1.3fr_1fr] gap-10 items-center">
              <div>
                <p class="font-o-mono text-xs uppercase tracking-[0.18em] opacity-70 mb-3">
                  This only works together
                </p>
                <h2 class="font-o-display font-bold text-3xl sm:text-5xl tracking-tight leading-[1.05]">
                  One restaurant can't feed a driver. Ten on one block can.
                </h2>
                <p class="mt-5 opacity-80 max-w-lg">
                  Drivers need steady orders, or they go back to DoorDash. That's why your neighborhood goes live when 10 restaurants join. Every owner you bring in means more orders, more drivers, and faster delivery for you. If we stay split up, the billion-dollar apps keep taking up to 30% of every order.
                </p>
              </div>
              <div
                class="rounded-2xl p-6"
                style="background: color-mix(in srgb, var(--bg) 8%, transparent)"
              >
                <div class="flex justify-between text-sm">
                  <span class="font-semibold">Capitol Hill</span><span class="font-o-mono tnum opacity-80">6 of 10 joined</span>
                </div>
                <div
                  class="h-2.5 rounded-full mt-3 overflow-hidden"
                  style="background: color-mix(in srgb, var(--bg) 15%, transparent)"
                >
                  <div class="h-full rounded-full bg-o-accent" style="width:60%"></div>
                </div>
                <p class="text-sm opacity-75 mt-3">4 more restaurants and your area goes live.</p>
                <button
                  id="inviteBtn"
                  type="button"
                  class="mt-5 w-full rounded-full bg-o-accent text-o-accentfg font-semibold py-3"
                >Invite a restaurant owner</button>
                <p id="inviteMsg" class="text-sm mt-3 font-o-mono break-all" hidden></p>
              </div>
            </div>
          </section>

          <!-- Regulars -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1.2fr_1fr] gap-10 items-center">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                Bring your regulars
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                Every bag you send out can bring a customer back direct.
              </h2>
              <p class="mt-4 text-o-muted max-w-lg">
                Put a {@company} slip in your takeout and dine-in bags. It has your own QR code, so we know which customers you brought.
              </p>
              <p class="mt-3 text-sm text-o-muted max-w-lg">
                Before you add slips to DoorDash or Uber Eats orders, check your agreement with them. Some apps have rules about this.
              </p>
              <button
                type="button"
                class="mt-6 rounded-full border border-o-line bg-o-surface px-5 py-3 font-semibold inline-flex items-center gap-2"
                disabled
              >
                <svg
                  width="18"
                  height="18"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  stroke-width="2"
                  stroke-linecap="round"
                  stroke-linejoin="round"
                ><path d="M12 4v11M7 10l5 5 5-5M5 20h14" /></svg>
                Download your slip (PDF) <span class="tbd ml-1">Design coming</span>
              </button>
            </div>
            <!-- Slip preview -->
            <div class="justify-self-center w-full max-w-[18rem] rotate-[-2deg]">
              <div class="ticket rounded-b-xl px-6 pt-8 pb-6 text-center">
                <div class="font-o-mono text-[10px] uppercase tracking-[0.2em] text-o-muted">
                  Thanks for ordering from
                </div>
                <div class="font-o-display font-extrabold text-xl mt-1">Ben's Pho House</div>
                <div class="perf my-4"></div>
                <div class="font-o-display font-bold text-lg leading-tight">
                  Order direct next time.
                </div>
                <p class="text-xs text-o-muted mt-1">Same food. More of your money stays with us.</p>
                <div class="mx-auto mt-4 w-24 h-24 rounded-lg bg-o-surface border border-o-line p-1.5">
                  <canvas id="qr" width="84" height="84" class="w-full h-full"></canvas>
                </div>
                <div class="font-o-display font-extrabold text-sm mt-3">{@company}</div>
              </div>
            </div>
          </section>

          <!-- Controls + timeline -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-2 gap-12">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                You're in control
              </p>
              <h2 class="font-o-display font-bold text-3xl tracking-tight">
                Your kitchen, your rules.
              </h2>
              <ul class="mt-6 grid gap-3">
                <li
                  :for={
                    item <- [
                      "Set your own menu prices",
                      "Pause orders when you're slammed",
                      "Mark items sold out",
                      "Set your hours and delivery distance",
                      "Remove a driver you don't want"
                    ]
                  }
                  class="flex gap-3"
                >
                  <span class="text-o-accent font-o-mono">→</span>{item}
                </li>
              </ul>
            </div>
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                After you sign up
              </p>
              <h2 class="font-o-display font-bold text-3xl tracking-tight">What happens next.</h2>
              <ol class="mt-6 grid gap-4 border-l-2 border-o-line pl-5">
                <li :for={
                  {day, text} <- [
                    {"Day 1", "Your menu is imported"},
                    {"Day 2", "Your driver counter card and slips are ready"},
                    {"Next", "You recruit drivers and invite neighbors"},
                    {"Go live", "When 10 restaurants in your area have joined"}
                  ]
                }>
                  <div class="font-o-mono text-xs text-o-muted">{day}</div>
                  <div class="font-semibold">{text}</div>
                </li>
              </ol>
            </div>
          </section>

          <!-- FAQ -->
          <section id="faq" class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.6fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
                Questions
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                What owners ask us.
              </h2>
            </div>
            <div class="flex flex-col divide-y divide-o-line border-y border-o-line">
              <details :for={{q, a, tbd} <- faq()} class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  {q}<span class="plus text-2xl text-o-accent leading-none">+</span>
                </summary>
                <p class="text-o-muted mt-2">{a} <span :if={tbd} class="tbd">{tbd}</span></p>
              </details>
            </div>
          </section>

          <!-- CTA -->
          <section id="start" class="py-16 border-t border-o-line text-center">
            <h2 class="font-o-display font-extrabold text-4xl sm:text-5xl tracking-tight">
              Still have questions?
            </h2>
            <p class="mt-3 text-o-muted">Talk to Jay, the founder. 15 minutes, no sales script.</p>
            <div class="mt-7 flex flex-wrap justify-center gap-3">
              <.link
                navigate={~p"/owner"}
                class="rounded-full bg-o-accent text-o-accentfg font-semibold px-6 py-3"
              >Check founding seats</.link>
              <.link
                navigate={~p"/contact"}
                class="rounded-full border border-o-line bg-o-surface font-semibold px-6 py-3"
              >Talk to Jay</.link>
            </div>
          </section>
        </main>

        <footer class="max-w-5xl mx-auto py-8 text-sm text-o-muted border-t border-o-line flex flex-wrap justify-between gap-3">
          <span class="font-o-display font-bold text-o-ink">{@company}</span>
          <span>Fair delivery for DC restaurants and drivers</span>
        </footer>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".HowPage">
      export default {
        mounted() {
          const root = this.el, $ = s => root.querySelector(s);
          const usd = n => '$' + Math.round(n).toLocaleString('en-US');
          const usd2 = n => '$' + n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
          const DAYS_PER_MONTH = 365 / 12;
          let per = 'day';

          // fee calculator: all in the browser, nothing saved or sent
          const calc = () => {
            const raw = Math.max(0, parseFloat($('#cOrders').value) || 0);
            const avg = Math.max(0, parseFloat($('#cAvg').value) || 0);
            const rate = +$('#cRate').value / 100;
            const fee = $('#cFounding').checked ? 0.5 : 1;
            const ordersMonth = per === 'day' ? raw * DAYS_PER_MONTH : raw * 52 / 12;
            const sales = ordersMonth * avg, big = sales * rate, ours = ordersMonth * fee;
            const card = ordersMonth * (avg * 0.029 + 0.30);
            const lose = Math.max(0, big - ours - card);
            $('#cRateOut').textContent = Math.round(rate * 100) + '%';
            $('#rRate').textContent = Math.round(rate * 100) + '%';
            $('#rOrders').textContent = `${Math.round(ordersMonth).toLocaleString('en-US')} orders × ${usd2(avg)}`;
            $('#rSales').textContent = usd(sales);
            $('#rBig').textContent = '−' + usd(big);
            $('#rFee').textContent = '−' + usd(ours);
            $('#rCard').textContent = '−' + usd(card);
            $('#rMonth').textContent = usd(lose);
            $('#rYear').textContent = usd(lose * 12);
            const oneBad = Math.max(1, Math.round(ordersMonth / 100));
            const left = lose - oneBad * avg;
            $('#rBad').innerHTML = ordersMonth < 1 ? '' :
              `Even if <strong>1 in 100</strong> orders goes wrong and you pay for it (${oneBad} × ${usd2(avg)}), you still keep <strong class="text-o-accent">${usd(Math.max(0, left))}</strong> more a month.`;
          };
          ['#cOrders', '#cAvg', '#cRate', '#cFounding'].forEach(s => $(s).addEventListener('input', calc));
          root.querySelectorAll('.seg').forEach(b => b.addEventListener('click', () => {
            if (b.dataset.per === per) return;
            const v = parseFloat($('#cOrders').value) || 0;
            per = b.dataset.per;
            $('#cOrders').value = per === 'week' ? Math.round(v * 7) : Math.round(v / 7);
            root.querySelectorAll('.seg').forEach(x => x.setAttribute('aria-pressed', String(x === b)));
            calc();
          }));
          calc();

          // invite (sample link for now)
          $('#inviteBtn').addEventListener('click', () => {
            const link = location.origin + '/owner?ref=bens-pho-house';
            const m = $('#inviteMsg'); m.hidden = false;
            try { navigator.clipboard.writeText(link).then(() => { m.textContent = 'Link copied: ' + link; }, () => { m.textContent = link; }); } catch { m.textContent = link; }
          });

          // sample QR on the slip
          const c = $('#qr'), x = c.getContext('2d'), n = 21, s = c.width / n;
          x.fillStyle = getComputedStyle(root).getPropertyValue('--ink').trim() || '#15211B';
          let seed = 11; const rnd = () => (seed = (seed * 9301 + 49297) % 233280) / 233280;
          for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
            const inF = (i < 8 && j < 8) || (i > n - 9 && j < 8) || (i < 8 && j > n - 9);
            if (!inF && rnd() > 0.5) x.fillRect(i * s, j * s, s, s);
          }
          const f = (cx, cy) => { x.fillRect(cx * s, cy * s, 7 * s, 7 * s); x.clearRect((cx + 1) * s, (cy + 1) * s, 5 * s, 5 * s); x.fillRect((cx + 2) * s, (cy + 2) * s, 3 * s, 3 * s); };
          f(0, 0); f(n - 7, 0); f(0, n - 7);
        }
      }
    </script>
    """
  end

  # {question, answer, "to be decided" note or nil}
  defp faq do
    [
      {"Do I have to quit DoorDash or Uber Eats?",
       "No. Keep them running while you try us. There's no exclusivity.", nil},
      {"Can your fee go up later?",
       "No. Your contract says we never charge more than $1 per order.", nil},
      {"How much less do founding restaurants pay?",
       "Half the normal fee, locked in for as long as you stay.", "To be decided: exact amount"},
      {"Who pays the driver?", "", "To be decided"},
      {"Who answers when a customer complains?", "", "To be decided"},
      {"Do I get my customers' contact info?",
       "Yes. They're your customers. If you leave, you take them with you.", nil},
      {"Can I leave anytime?", "Yes. No cancellation fee.", nil},
      {"How do you get more customers ?", "We are constantly working on marketing channels to get the customers.", nil}
    ]
  end
end
