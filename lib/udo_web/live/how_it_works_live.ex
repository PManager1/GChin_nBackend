defmodule UdoWeb.HowItWorksLive do
  use UdoWeb, :live_view

  # /howitworks — how it works for restaurant owners. Design copied from testPages/New/bigshift-how-it-works-page.html
  # (same way as OwnerLive). The fee calculator and sample QR run in the browser
  # (.HowPage hook); nothing is saved or sent. No made-up counts; invites start on /owner. The company name comes from Udo.SiteVariables.
  # The restaurant count (headline, "goes live when ...") is the "ten_restaurants" Content variable
  # on /a/sitesettings; when it's not set the text stays as written ("Five", "10").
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
       show_header: false,
       show_footer: true,
       company: Udo.SiteVariables.company_name(),
       ten_restaurants: Udo.SiteVariables.content("ten_restaurants")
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
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6; --shadow: rgba(21,33,27,.14);
      }
      [data-theme="dark"] #how-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328; --shadow: rgba(0,0,0,.45); color-scheme: dark;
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
      #how-page .tier[aria-checked="true"] { background: var(--accent); color: var(--accent-fg); border-color: var(--accent); }
      #how-page input[type=range] { accent-color: var(--accent); }
      #how-page details > summary { list-style: none; cursor: pointer; }
      #how-page details > summary::-webkit-details-marker { display: none; }
      #how-page details[open] .plus { transform: rotate(45deg); }
      #how-page .plus { transition: transform .2s; }
      #how-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @media (prefers-reduced-motion: reduce) { #how-page .plus { transition: none; } }
    </style>

    <div id="how-page" data-company={@company} phx-hook=".HowPage" phx-update="ignore">
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto flex items-center justify-between py-6">
          <a href="#top" class="cursor-pointer font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo
            first_class="text-o-accentink"
            rest_class=""
          /></a>
          <nav class="flex items-center gap-5 text-sm">
            <a href="#calc" class="cursor-pointer hidden sm:inline text-o-muted hover:text-o-ink">Calculator</a>
            <a href="#faq" class="cursor-pointer hidden sm:inline text-o-muted hover:text-o-ink">Questions</a>
            <a
              href={~p"/owner"}
              class="cursor-pointer rounded-full bg-o-accent text-o-accentfg px-4 py-2 font-semibold"
            >Check founding seats</a>
          </nav>
        </header>

        <main id="top" class="max-w-5xl mx-auto">
          <!-- Hero -->
          <section class="pt-10 sm:pt-16 pb-12">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-5">
              How it works · for restaurant owners
            </p>
            <h1 class="font-o-display font-extrabold text-5xl sm:text-7xl leading-[1] tracking-tight max-w-3xl">
              You cook.<br />We deliver.<br /><span class="text-o-accentink">You pay 0%.</span>
            </h1>
            <p class="mt-6 text-lg text-o-muted max-w-xl">
              The big apps take up to 30% of every order. That's 40% of your profit. {@company} takes no commission. Customers pay us a flat $1 instead.
            </p>

            <!-- Deal in one box -->
            <div class="mt-10 rounded-2xl border border-o-line bg-o-surface grid sm:grid-cols-2 lg:grid-cols-5 divide-y sm:divide-y-0 lg:divide-x divide-[var(--line)]">
              <div class="p-5">
                <div class="font-o-display font-bold text-2xl tnum">0%</div><div class="text-sm text-o-muted mt-1">
                  commission. Founding seats lock it for life.
                </div>
              </div>
              <div class="p-5">
                <div class="font-o-display font-bold text-2xl">We</div><div class="text-sm text-o-muted mt-1">
                  handle all card payments and send you the money.
                </div>
              </div>
              <div class="p-5">
                <div class="font-o-display font-bold text-2xl">Yours</div><div class="text-sm text-o-muted mt-1">
                  Your menu, your prices, your kitchen. We just deliver.
                </div>
              </div>
              <div class="p-5">
                <div class="font-o-display font-bold text-2xl">No</div><div class="text-sm text-o-muted mt-1">
                  lock-in. Keep your other apps. Leave anytime.
                </div>
              </div>
              <div class="p-5">
                <div class="font-o-display font-bold text-2xl">Fair</div><div class="text-sm text-o-muted mt-1">
                  You cover mistakes from your kitchen. That's the deal.
                </div>
              </div>
            </div>
          </section>

          <!-- Calculator -->
          <section id="calc" class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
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

          <!-- How an order works -->
          <section class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
              How an order works
            </p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
              Six steps, start to finish.
            </h2>
            <ol class="mt-8 grid sm:grid-cols-2 lg:grid-cols-3 gap-x-10 gap-y-8">
              <li>
                <div class="font-o-mono text-xs text-o-muted">01</div><h3 class="font-semibold text-lg mt-1">
                  Sign up
                </h3><p class="text-o-muted mt-1">
                  Paste your DoorDash or Uber Eats link. We import your menu in about a minute.
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">02</div><h3 class="font-semibold text-lg mt-1">
                  A customer orders
                </h3><p class="text-o-muted mt-1">
                  The order shows up on your phone or tablet with a sound alert.
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">03</div><h3 class="font-semibold text-lg mt-1">
                  You accept and cook
                </h3><p class="text-o-muted mt-1">
                  You set the prep time. Busy? Pause orders with one tap.
                </p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">04</div><h3 class="font-semibold text-lg mt-1">
                  A driver picks it up
                </h3><p class="text-o-muted mt-1">Drivers you recruited see your orders first.</p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">05</div><h3 class="font-semibold text-lg mt-1">
                  The customer gets it
                </h3><p class="text-o-muted mt-1">They track the driver live on a map.</p>
              </li>
              <li>
                <div class="font-o-mono text-xs text-o-muted">06</div><h3 class="font-semibold text-lg mt-1">
                  You get paid
                </h3><p class="text-o-muted mt-1">
                  Money goes to your bank account. How often:
                  <span class="text-o-muted">Coming soon. Ask Jay.</span>
                </p>
              </li>
            </ol>
          </section>

          <!-- Payments -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.3fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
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
                <span class="text-o-muted">We take out card processing only, then pay you. Customers pay our $1.</span>
              </li>
              <li>
                <span class="font-semibold">Every order on one statement.</span>
                <span class="text-o-muted">What the customer paid, what came out, and what you got.</span>
              </li>
              <li>
                <span class="font-semibold">Tips go to the driver.</span>
                <span class="text-o-muted">All of it.</span>
              </li>
            </ul>
          </section>

          <!-- When something goes wrong -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.3fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
                When something goes wrong
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                Straight answers, no fine print.
              </h2>
            </div>
            <div class="grid gap-6">
              <div>
                <h3 class="font-semibold text-lg">Wrong or cold food from your kitchen</h3><p class="text-o-muted mt-1">
                  You cover it. That's how we keep you at 0% instead of 30%.
                </p>
              </div>
              <div>
                <h3 class="font-semibold text-lg">Late or damaged on the way</h3><p class="text-o-muted mt-1">
                  Coming soon. Ask Jay.
                </p>
              </div>
              <div class="rounded-2xl bg-o-tint p-5">
                <h3 class="font-semibold">Why it's still worth it</h3>
                <p class="mt-1 text-[15px]" id="badExample"></p>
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
                  One restaurant can't feed a driver. {@ten_restaurants || "Five"} on one block can.
                </h2>
                <p class="mt-5 opacity-80 max-w-lg">
                  Drivers need steady orders, or they go back to DoorDash. That's why your neighborhood goes live when {@ten_restaurants ||
                    "10"} restaurants join. Every owner you bring in means more orders, more drivers, and faster delivery for you. If we stay split up, the billion-dollar apps keep taking up to 30% of every order.
                </p>
              </div>
              <div
                class="rounded-2xl p-6"
                style="background: color-mix(in srgb, var(--bg) 8%, transparent)"
              >
                <p class="font-semibold">
                  Your area goes live when {@ten_restaurants || "10"} restaurants near each other join.
                </p>
                <p class="text-sm opacity-75 mt-2">
                  Claim your seat to get your own invite link for owners near you.
                </p>
                <a
                  href={~p"/owner" <> "#claim"}
                  class="mt-5 block text-center w-full rounded-full bg-o-accent text-o-accentfg font-semibold py-3"
                >Claim your seat</a>
              </div>
            </div>
          </section>

          <!-- Regulars -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-[1.2fr_1fr] gap-10 items-center">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
                Tell your regulars
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                Every bag you send out can bring a customer to you via {@company}. (you lose $0)
              </h2>
              <p class="mt-4 text-o-muted max-w-lg">
                Put a {@company} slip in your takeout and dine-in bags. Each slip has a QR code tied to your restaurant, so we can count your referrals.
              </p>
              <p class="mt-3 text-sm text-o-muted max-w-lg">
                Before you add slips to DoorDash or Uber Eats orders, check your agreement with them. Some apps have rules about this.
              </p>
            </div>
            <!-- Slip preview -->
            <div class="justify-self-center w-full max-w-[18rem] rotate-[-2deg]">
              <div class="ticket rounded-b-xl px-6 pt-8 pb-6 text-center">
                <div class="font-o-mono text-[10px] uppercase tracking-[0.2em] text-o-muted">
                  Thanks for ordering from
                </div>
                <div class="font-o-display font-extrabold text-xl mt-1">Your Restaurant</div>
                <div class="perf my-4"></div>
                <div class="font-o-display font-bold text-lg leading-tight">
                  Order direct next time.
                </div>
                <p class="text-xs text-o-muted mt-1">Same food. More of your money stays with us.</p>
                <div class="mx-auto mt-4 w-24 h-24 rounded-lg bg-o-surface border border-o-line p-1.5">
                  <canvas id="qr" width="84" height="84" class="w-full h-full"></canvas>
                </div>
                <div class="font-o-display font-extrabold text-sm mt-3">
                  <UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" />
                </div>
              </div>
              <div class="text-center text-[11px] text-o-muted mt-2">Example</div>
            </div>
          </section>

          <!-- Controls + timeline -->
          <section class="py-14 border-t border-o-line grid lg:grid-cols-2 gap-12">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
                You're in control
              </p>
              <h2 class="font-o-display font-bold text-3xl tracking-tight">
                Your kitchen, your rules.
              </h2>
              <ul class="mt-6 grid gap-3">
                <li class="flex gap-3">
                  <span class="text-o-accentink font-o-mono">→</span>Set your own menu prices
                </li>
                <li class="flex gap-3">
                  <span class="text-o-accentink font-o-mono">→</span>Pause orders when you're slammed
                </li>
                <li class="flex gap-3">
                  <span class="text-o-accentink font-o-mono">→</span>Mark items sold out
                </li>
                <li class="flex gap-3">
                  <span class="text-o-accentink font-o-mono">→</span>Set your hours and delivery distance
                </li>
                <li class="flex gap-3">
                  <span class="text-o-accentink font-o-mono">→</span>Remove a driver you don't want
                </li>
              </ul>
            </div>
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
                After you sign up
              </p>
              <h2 class="font-o-display font-bold text-3xl tracking-tight">What happens next.</h2>
              <ol class="mt-6 grid gap-4 border-l-2 border-o-line pl-5">
                <li>
                  <div class="font-o-mono text-xs text-o-muted">Day 1</div><div class="font-semibold">
                    Your menu is imported
                  </div>
                </li>
                <li>
                  <div class="font-o-mono text-xs text-o-muted">Day 2</div><div class="font-semibold">
                    Your driver counter card and slips are ready
                  </div>
                </li>
                <li>
                  <div class="font-o-mono text-xs text-o-muted">Next</div><div class="font-semibold">
                    You recruit drivers and invite neighbors
                  </div>
                </li>
                <li>
                  <div class="font-o-mono text-xs text-o-muted">Go live</div><div class="font-semibold">
                    When {@ten_restaurants || "10"} restaurants in your area have joined
                  </div>
                </li>
              </ol>
            </div>
          </section>

          <!-- FAQ -->
          <section id="faq" class="py-14 border-t border-o-line grid lg:grid-cols-[1fr_1.6fr] gap-8">
            <div>
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">
                Questions
              </p>
              <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">
                What owners ask us.
              </h2>
            </div>
            <div class="flex flex-col divide-y divide-[var(--line)] border-y border-o-line">
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  Do I have to quit DoorDash or Uber Eats?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">
                  No. Keep them running while you try us. There's no exclusivity.
                </p>
              </details>
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  Can your fee go up later?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">
                  No. The rate you lock, 0%, 25¢ or 50¢, is in your contract for life. Restaurants after seat 15 never pay more than $1 an order.
                </p>
              </details>
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  What do founding restaurants pay?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">
                  Each zip code has 15 founding seats. Seats 1–5: 0% for life. Seats 6–10: 25¢ an order. Seats 11–15: 50¢ an order. To lock your seat, within 30 days: keep 5 active drivers, bring in 1 restaurant near you, and finish your first 10 deliveries.
                </p>
              </details>
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  Who pays the driver?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">
                  The customer pays a delivery fee, and 100% of it goes to the driver, plus every tip.
                </p>
              </details>
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  Do you take catering orders?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">
                  Yes. Catering orders work the same way: 0% commission.
                </p>
              </details>
              <details class="py-4">
                <summary class="flex justify-between items-center gap-4 font-semibold text-lg">
                  Can I leave anytime?<span class="plus text-2xl text-o-accentink leading-none">+</span>
                </summary><p class="text-o-muted mt-2">Yes. No cancellation fee.</p>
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
              <a
                href={~p"/owner"}
                class="cursor-pointer rounded-full bg-o-accent text-o-accentfg font-semibold px-6 py-3"
              >Check founding seats</a>
              <a
                href={~p"/contact"}
                class="cursor-pointer rounded-full border border-o-line bg-o-surface font-semibold px-6 py-3"
              >Talk to Jay</a>
            </div>
          </section>
        </main>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".HowPage">
      export default {
        mounted() {
            const root = this.el;
          const $ = s => root.querySelector(s);
          const company = root.dataset.company;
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

            // fixed example for the "goes wrong" section
            (() => {
              const orders = 100, avg = 30, big = orders * avg * 0.30, ours = 0;
              $('#badExample').innerHTML = `Say you do ${orders} orders a month at $${avg} each. A 30% app takes about <strong>$${big}</strong>. ${company} takes <strong>$${ours}</strong>. Even if one order goes wrong and you cover the full $${avg}, you still save about <strong class="text-o-accentink">$${big - ours - avg}</strong> that month.`;
            })();

            // sample QR on slip
            (function qr() {
              const c = $('#qr'), x = c.getContext('2d'), n = 21, s = c.width / n;
              x.fillStyle = getComputedStyle(root).getPropertyValue('--ink').trim() || '#15211B';
              let seed = 11; const rnd = () => (seed = (seed * 9301 + 49297) % 233280) / 233280;
              for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
                const inF = (i < 8 && j < 8) || (i > n-9 && j < 8) || (i < 8 && j > n-9);
                if (!inF && rnd() > 0.5) x.fillRect(i*s, j*s, s, s);
              }
              const f = (cx, cy) => { x.fillRect(cx*s, cy*s, 7*s, 7*s); x.clearRect((cx+1)*s, (cy+1)*s, 5*s, 5*s); x.fillRect((cx+2)*s, (cy+2)*s, 3*s, 3*s); };
              f(0,0); f(n-7,0); f(0,n-7);
            })();
        }
      }
    </script>
    """
  end
end
