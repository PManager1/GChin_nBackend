defmodule UdoWeb.HomeLive do
  use UdoWeb, :live_view

  # Home page. Design copied from testPages/New/bigshift-home-page.html (same way as OwnerLive).
  # The site header stays on this page. The car animation in the phone mockup runs in the
  # browser (.HomePage hook, on #track-phone only, so the rest of the page can update).
  # "Request a restaurant" saves a lead (Udo.Leads.request_restaurant/1). Page colors use the "o-" Tailwind names (see app.css); their vars
  # are set on #home-page.


  # @impl true
  # def mount(_params, _session, socket) do
  #   # Remove the manual token lookup here since on_mount already populated socket.assigns.current_user
  #   {:ok,
  #   assign(socket,
  #     cart_count: 0,
  #     current_address: "123 Main St",
  #     cart_open: false
  #   ), layout: {UdoWeb.Layouts, :app}}
  # end

  @empty_request %{"restaurant" => "", "zip" => "", "contact" => "", "website" => ""}

  @impl true
  def mount(_params, _session, socket) do
    current_user = socket.assigns[:current_user]

    current_address =
      if current_user do
        case Udo.Addresses.get_default_address(current_user.id) do
          nil -> "Select Location"
          address -> address.display
        end
      else
        "Select Location"
      end

    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: current_address,
       cart_open: false,
       full_bleed: true,
       show_footer: true,
       page_title: "Fair delivery",
       request_open: false,
       request_sent: false,
       request_error: nil,
       ip: UdoWeb.ContactLive.visitor_ip(socket),
       request_form: to_form(@empty_request, as: :request),
       site_url: UdoWeb.Endpoint.url(),
       share_posts: share_posts(Udo.SiteVariables.company_name(), UdoWeb.Endpoint.host()),
       company: Udo.SiteVariables.company_name()
     ), layout: {UdoWeb.Layouts, :app}}
  end


  # Ready-made posts for "Help spread the word". Name and domain come from the site settings.
  defp share_posts(company, domain) do
    [
      "Tired of paying high service fees? #{company} charges $1 flat. Same food, no markups.  #MakeTheShift"
    ]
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
      #home-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6;
        --night: #0F1A14; --night-fg: #EEF3EF; --night-muted: #9AABA1; --night-accent: #5ED19A; --night-line: #26362D;
        --map: #EEF2EA; --road: #FFFFFF; --block: #E1E8DD; --park: #CFE3D3; --water: #CFE0E6;
        --shadow: rgba(21,33,27,.16);
      }
      [data-theme="dark"] #home-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328;
        --night: #0A110D; --night-fg: #EEF3EF; --night-muted: #9AABA1; --night-accent: #5ED19A; --night-line: #22312A;
        --map: #16201A; --road: #26332B; --block: #1C2721; --park: #1E3326; --water: #18282E;
        --shadow: rgba(0,0,0,.5); color-scheme: dark;
      }
      #home-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 17px; }
      #home-page h1, #home-page h2, #home-page h3 { text-wrap: balance; }
      #home-page .tnum { font-variant-numeric: tabular-nums; }
      #home-page .eyebrow { font-family: "JetBrains Mono", ui-monospace, monospace; font-size: 12px; letter-spacing: .18em; text-transform: uppercase; }
      #home-page .arrow-link .arr { transition: transform .2s ease; }
      #home-page .arrow-link:hover .arr { transform: translateX(10px); }
      #home-page .ticket { background: var(--paper); border: 1px solid var(--line); box-shadow: 0 40px 70px -45px var(--shadow);
        -webkit-mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x;
                mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x; }
      #home-page .perf { border-top: 2px dashed var(--line); }
      #home-page .m-bg { fill: var(--map); } #home-page .m-block { fill: var(--block); } #home-page .m-park { fill: var(--park); } #home-page .m-water { fill: var(--water); }
      #home-page .m-road { stroke: var(--road); fill: none; stroke-linecap: round; }
      #home-page .m-route { stroke: var(--accent); fill: none; stroke-linecap: round; stroke-linejoin: round; }
      #home-page .m-route-ghost { stroke: var(--accent); opacity: .25; fill: none; stroke-linecap: round; stroke-linejoin: round; }
      #home-page .m-pin { fill: var(--accent); } #home-page .m-pin-ring { fill: var(--accent); opacity: .18; }
      #home-page .m-ink { fill: var(--ink); } #home-page .m-surface { fill: var(--surface); } #home-page .m-fg { fill: var(--accent-fg); }
      #home-page .m-label { fill: var(--ink); font: 600 10px Figtree, system-ui, sans-serif; }
      #home-page .m-label-fg { fill: var(--accent-fg); font: 700 10px Figtree, system-ui, sans-serif; }
      #home-page .frame { background: var(--surface); border: 1px solid var(--line); box-shadow: 0 50px 90px -50px var(--shadow), 0 2px 6px -2px var(--shadow); }
      #home-page .phone { background: #0B0F0D; border-radius: 52px; padding: 12px; box-shadow: 0 60px 100px -50px var(--shadow), inset 0 0 0 1.5px #2A322D; }
      #home-page .phone-screen { border-radius: 40px; overflow: hidden; background: var(--surface); position: relative; }
      #home-page details > summary { list-style: none; cursor: pointer; }
      #home-page details > summary::-webkit-details-marker { display: none; }
      #home-page details[open] .plus { transform: rotate(45deg); }
      #home-page .plus { transition: transform .2s; }
      @keyframes home-pulse-ring { 0% { transform: scale(.6); opacity: .5 } 100% { transform: scale(2.2); opacity: 0 } }
      #home-page .pulse { transform-origin: center; transform-box: fill-box; animation: home-pulse-ring 2.2s ease-out infinite; }
      #home-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 3px; }
      @media (prefers-reduced-motion: reduce) { #home-page .pulse { animation: none; } #home-page .arrow-link .arr, #home-page .plus { transition: none; } }
    </style>

    <div id="home-page">
      <!-- HERO -->
      <header class="bg-o-night text-o-nightfg px-4 sm:px-6">

        <section id="top" class="max-w-7xl mx-auto pt-16 sm:pt-28 pb-20 sm:pb-28">
          <h1 class="font-o-display font-bold text-[44px] sm:text-[76px] lg:text-[80px] leading-[0.98] tracking-[-0.03em] max-w-[1100px]">
            0% commission. $1 flat. <span class="text-o-nightaccent"><br/> No billionaires in the middle.</span>
          </h1>
          <p class="mt-10 font-o-mono text-[15px] sm:text-base leading-[1.85] text-o-nightmuted max-w-[620px]">
            {@company} is food delivery for independent restaurants. Restaurants pay <span class="text-o-nightfg">0% commission</span>. Customers pay a <span class="text-o-nightfg">flat $1</span> service fee. Drivers keep <span class="text-o-nightfg">every dollar</span> of the delivery fee and tip.
          </p>
          <div class="mt-16 sm:mt-24 flex flex-col sm:flex-row sm:items-end gap-10 sm:gap-16">
            <a href={~p"/owner"} class="cursor-pointer arrow-link group border-t-2 border-o-nightfg pt-4 w-[260px] sm:w-[320px] flex items-center justify-between">
              <span class="text-2xl sm:text-[30px] font-light">I own a restaurant</span>
              <svg class="arr w-5 h-5" viewBox="0 0 17 14" fill="currentColor"><path d="m16 7 .354-.354.353.354-.353.354zM1 7.5a.5.5 0 0 1 0-1zM10.354.646l6 6-.708.708-6-6zm6 6.708-6 6-.708-.708 6-6zM16 7.5H1v-1h15z"/></svg>
            </a>
            <div class="flex gap-10 text-lg">
              <a href="#why-drivers" class="cursor-pointer arrow-link border-t border-o-nightline pt-3 w-[150px] flex items-center justify-between text-o-nightmuted hover:text-o-nightfg">I drive <span class="arr">→</span></a>
              <a href="#why-customers" class="cursor-pointer arrow-link border-t border-o-nightline pt-3 w-[150px] flex items-center justify-between text-o-nightmuted hover:text-o-nightfg">I order food <span class="arr">→</span></a>
            </div>
          </div>
        </section>
      </header>




      <main>
        <!-- WHAT -->
        <section class="border-b border-o-line px-4 sm:px-6">
          <div class="max-w-7xl mx-auto py-20 lg:py-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">What</h2>
            <p class="text-[24px] sm:text-[34px] leading-[1.4] tracking-[-0.01em] max-w-[1000px]">
              {@company} is a delivery network built for the restaurants on your block, not for Wall Street. We charge a flat dollar per order and nothing else. The restaurant keeps its money, the driver keeps the delivery fee and tip, and you pay what's on the menu.
            </p>
          </div>
        </section>

        <!-- WHY -->
        <section id="why" class="px-4 sm:px-6">
          <h2 class="max-w-7xl mx-auto font-o-display text-[30px] sm:text-[34px] font-medium pt-20 lg:pt-36 pb-6 sm:pb-10">Why</h2>

          <div class="max-w-7xl mx-auto border-b border-o-line">
            <div class="grid lg:grid-cols-2 gap-y-10 pb-16 lg:pb-24">
              <div class="lg:pr-16 lg:pt-10">
                <p class="font-o-mono text-sm text-o-muted">01 · Restaurants</p>
                <p class="font-o-display font-bold text-[48px] sm:text-[72px] lg:text-[96px] leading-[1.02] tracking-[-0.03em] mt-8">Keep what you cook.</p>
              </div>
              <div class="bg-o-night text-o-nightfg rounded-3xl lg:rounded-none p-8 sm:p-14">
                <p class="font-o-mono text-sm text-o-nightmuted">01</p>
                <p class="font-o-display font-bold text-[56px] sm:text-[80px] leading-none mt-8 tnum">0%</p>
                <p class="text-xl sm:text-2xl mt-2">commission. Not 15%. Not 30%.</p>
                <p class="text-[17px] leading-[1.8] text-o-nightmuted mt-10 max-w-lg">The big apps take up to 30% of every order. That's 40% of your profit. {@company} takes nothing from the restaurant. You pay card processing, like any card sale in your store, and that's it.</p>
                <a href={~p"/owner"} class="cursor-pointer arrow-link inline-flex items-center gap-3 mt-10 border-b border-o-nightfg pb-1 font-semibold">See the owner deal <span class="arr">→</span></a>
              </div>
            </div>
          </div>

          <div id="why-customers" class="max-w-7xl mx-auto border-b border-o-line">
            <div class="grid lg:grid-cols-2 gap-y-10 py-16 lg:py-24">
              <div class="lg:pr-16 lg:pt-10">
                <p class="font-o-mono text-sm text-o-muted">02 · Customers</p>
                <p class="font-o-display font-bold text-[48px] sm:text-[72px] lg:text-[96px] leading-[1.02] tracking-[-0.03em] mt-8">Pay what's on the menu.</p>
              </div>
              <div class="bg-o-night text-o-nightfg rounded-3xl lg:rounded-none p-8 sm:p-14">
                <p class="font-o-mono text-sm text-o-nightmuted">02</p>
                <p class="font-o-display font-bold text-[56px] sm:text-[80px] leading-none mt-8 tnum">$1</p>
                <p class="text-xl sm:text-2xl mt-2">service fee. Flat. Every order.</p>
                <p class="text-[17px] leading-[1.8] text-o-nightmuted mt-10 max-w-lg">No percentage service fees that grow with your order. We ask every restaurant to keep its in-store prices, and with no commission to cover, they can. Look for the "In-store prices" badge.</p>
                <a href="#receipt" class="cursor-pointer arrow-link inline-flex items-center gap-3 mt-10 border-b border-o-nightfg pb-1 font-semibold">See a receipt <span class="arr">→</span></a>
              </div>
            </div>
          </div>
          <div id="why-drivers" class="max-w-7xl mx-auto border-b border-o-line">
            <div class="grid lg:grid-cols-2 gap-y-10 py-16 lg:py-24">
              <div class="lg:pr-16 lg:pt-10">
                <p class="font-o-mono text-sm text-o-muted">03 · Drivers</p>
                <p class="font-o-display font-bold text-[48px] sm:text-[72px] lg:text-[96px] leading-[1.02] tracking-[-0.03em] mt-8">Paid like it matters.</p>
              </div>
              <div class="bg-o-night text-o-nightfg rounded-3xl lg:rounded-none p-8 sm:p-14">
                <p class="font-o-mono text-sm text-o-nightmuted">03</p>
                <p class="font-o-display text-[34px] sm:text-[44px] leading-[1.15] mt-8">"Base pay on the big apps can be as low as $2 a trip."</p>
                <p class="text-[17px] leading-[1.8] text-o-nightmuted mt-10 max-w-lg">Gas keeps going up. The pay doesn't. At {@company}, we set delivery pay by distance and time, and drivers keep 100% of the delivery fee and 100% of every tip. No games, no hidden cuts.</p>
                <p class="text-xl sm:text-2xl font-semibold mt-10">No billionaire middleman. More left for your tip.</p>
                <p class="text-[17px] leading-[1.8] text-o-nightmuted mt-3 max-w-lg">When customers aren't paying marked-up prices and $5 service fees, they have more left to tip you. It's not complicated.</p>
                <a href="#faq" class="cursor-pointer arrow-link inline-flex items-center gap-3 mt-10 border-b border-o-nightfg pb-1 font-semibold">Drive with {@company} <span class="arr">→</span></a>
              </div>
            </div>
          </div>

        </section>

        <!-- 40% -->
        <section class="px-4 sm:px-6 border-b border-o-line">
          <div class="max-w-7xl mx-auto py-24 lg:py-40">
            <p class="eyebrow text-o-accentink">The real number</p>
            <h2 class="font-o-display font-bold text-[52px] sm:text-[88px] lg:text-[120px] leading-[0.95] tracking-[-0.035em] mt-8 max-w-[1150px]">They take 40% of your profit. <span class="text-o-accentink">It's time we take it back.</span></h2>
            <p class="font-o-mono text-[15px] leading-[1.85] text-o-muted mt-10 max-w-[640px]">That's over 40% of your gross profit, what's left after food costs. On a $30 order you clear about $1.50. They take $9.</p>
            <p class="font-o-display font-bold text-[28px] sm:text-[36px] leading-[1.15] mt-10 max-w-[900px]">The chains got a discount. You got the bill.</p>
          </div>
        </section>

        <!-- TOGETHER -->
        <section id="unite" class="px-4 sm:px-6 border-b border-o-line">
          <div class="max-w-7xl mx-auto py-20 lg:py-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">Together</h2>
            <div class="min-w-0">
              <p class="font-o-display font-bold text-[40px] sm:text-[64px] lg:text-[80px] leading-[1.02] tracking-[-0.03em] max-w-[1000px]">One restaurant can't keep a driver busy. Five can.</p>
              <p class="text-lg sm:text-xl leading-[1.8] text-o-muted mt-10 max-w-2xl">A driver needs steady orders all night. If you're the only restaurant on {@company}, your driver waits, then goes back to DoorDash. When the restaurants on your block share the same drivers, every driver stays busy and your food goes out fast. Alone, we pay their 30%. Together, we don't. Our unity is our strength.</p>
              <div class="mt-14 border-t border-o-line pt-10 max-w-3xl">
                <p class="font-o-mono text-sm text-o-muted">"But the apps bring us customers."</p>
                <p class="font-o-display font-bold text-[28px] sm:text-[36px] leading-[1.15] mt-4">When everyone on social media is posting how much they saved by making the shift to {@company}, guess where people will order next?</p>
              </div>
            </div>
          </div>
        </section>

        <!-- CATERING -->
        <section id="catering" class="bg-o-night text-o-nightfg px-4 sm:px-6">
          <div class="max-w-7xl mx-auto py-24 lg:py-36 grid lg:grid-cols-[1.2fr_1fr] gap-14 items-end">
            <div>
              <p class="eyebrow text-o-nightaccent">Catering</p>
              <h2 class="font-o-display font-bold text-[44px] sm:text-[72px] lg:text-[88px] leading-[1] tracking-[-0.03em] mt-8">Now they want your catering too.</h2>
            </div>
            <div>
              <p class="text-lg sm:text-xl leading-[1.8] text-o-nightmuted">Uber bought ezCater for $2.3 billion. Catering orders are your biggest orders. Who do you think pays off that $2.3 billion price tag?</p>
              <p class="text-lg sm:text-xl leading-[1.8] mt-6">{@company} takes catering orders too, at 0% commission. We need our own juggernaut. This is it.</p>
            </div>
          </div>
        </section>

           <!-- THE INFRASTRUCTURE -->
        <section id="infrastructure" class="px-4 sm:px-6">
          <div class="max-w-7xl mx-auto pt-20 lg:pt-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">The infrastructure</h2>
            <p class="text-[24px] sm:text-[34px] leading-[1.4] tracking-[-0.01em] max-w-[900px]"> More than the big apps give you. Built for the restaurant, not the shareholders.</p>
          </div>

          <!-- Scene 1: control -->
          <div class="max-w-7xl mx-auto grid lg:grid-cols-[0.8fr_1.4fr] gap-12 lg:gap-16 items-center py-20 lg:py-32 border-b border-o-line">
            <div class="min-w-0">
              <p class="eyebrow text-o-accentink">For restaurants</p>
              <h3 class="font-o-display font-bold text-[40px] sm:text-[56px] leading-[1.02] tracking-[-0.02em] mt-5">You're in control.</h3>
              <p class="text-lg leading-[1.8] text-o-muted mt-6 max-w-md">Every order and every driver on one live map. Pause orders when the kitchen is slammed. Choose who carries your food.</p>
            </div>
            <!-- Dashboard mockup -->
            <div class="min-w-0">
              <div class="frame rounded-2xl overflow-hidden">
                <div class="flex items-center gap-2 px-4 h-10 border-b border-o-line">
                  <span class="w-2.5 h-2.5 rounded-full bg-o-line"></span><span class="w-2.5 h-2.5 rounded-full bg-o-line"></span><span class="w-2.5 h-2.5 rounded-full bg-o-line"></span>
                  <span class="ml-3 font-o-mono text-[11px] text-o-muted truncate">{UdoWeb.Endpoint.host()}/kitchen</span>
                </div>
                <div class="grid sm:grid-cols-[230px_1fr]">
                  <div class="border-b sm:border-b-0 sm:border-r border-o-line p-4 flex flex-col gap-3 text-[13px]">
                    <div class="flex items-center justify-between">
                      <span class="font-o-display font-bold text-base">Ben's Pho House</span>
                    </div>
                    <div class="flex items-center justify-between rounded-xl bg-o-tint px-3 py-2">
                      <span class="font-semibold">Taking orders</span>
                      <span class="w-9 h-5 rounded-full bg-o-accent relative"><span class="absolute right-0.5 top-0.5 w-4 h-4 rounded-full bg-o-surface"></span></span>
                    </div>
                    <div class="grid grid-cols-3 gap-2 text-center">
                      <div><div class="font-o-display font-bold text-lg tnum">38</div><div class="text-[10px] text-o-muted">orders</div></div>
                      <div><div class="font-o-display font-bold text-lg tnum">6</div><div class="text-[10px] text-o-muted">drivers</div></div>
                      <div><div class="font-o-display font-bold text-lg tnum">24m</div><div class="text-[10px] text-o-muted">avg time</div></div>
                    </div>
                    <div class="eyebrow text-[10px] text-o-muted mt-1">Live orders</div>
                    <div class="flex flex-col divide-y divide-[var(--line)]">
                      <div class="py-2 flex justify-between gap-2"><div><div class="font-semibold">#4471 · Marcus</div><div class="text-o-muted text-[11px]">2 × Pho Tai, Spring rolls</div></div><span class="self-start rounded-full bg-o-accent text-o-accentfg text-[10px] font-bold px-2 py-0.5">On the way</span></div>
                      <div class="py-2 flex justify-between gap-2"><div><div class="font-semibold">#4472 · Dana</div><div class="text-o-muted text-[11px]">Banh mi, Iced coffee</div></div><span class="self-start rounded-full border border-o-line text-[10px] font-bold px-2 py-0.5">Pickup 2m</span></div>
                      <div class="py-2 flex justify-between gap-2"><div><div class="font-semibold">#4473 · Leo</div><div class="text-o-muted text-[11px]">Bun cha, Pho Ga</div></div><span class="self-start rounded-full bg-o-tint text-o-accentink text-[10px] font-bold px-2 py-0.5">Cooking</span></div>
                    </div>
                  </div>
                  <div class="relative min-w-0">
                    <svg viewBox="0 0 520 380" class="w-full h-auto block" role="img" aria-label="Map of live drivers around the restaurant">
                      <rect class="m-bg" width="520" height="380"/>
                      <path class="m-water" d="M0 300 C80 280 140 330 230 320 S380 360 520 330 V380 H0Z"/>
                      <rect class="m-park" x="320" y="40" width="120" height="80" rx="10"/>
                      <g class="m-block">
                        <rect x="20" y="20" width="110" height="70" rx="6"/><rect x="150" y="20" width="150" height="70" rx="6"/><rect x="460" y="20" width="60" height="100" rx="6"/>
                        <rect x="20" y="110" width="110" height="80" rx="6"/><rect x="150" y="110" width="70" height="80" rx="6"/><rect x="240" y="110" width="60" height="80" rx="6"/><rect x="320" y="140" width="190" height="50" rx="6"/>
                        <rect x="20" y="210" width="200" height="70" rx="6"/><rect x="240" y="210" width="120" height="70" rx="6"/><rect x="380" y="210" width="130" height="70" rx="6"/>
                      </g>
                      <g class="m-road" stroke-width="8"><path d="M0 100 H520"/><path d="M0 200 H520"/><path d="M140 0 V300"/><path d="M310 0 V320"/><path d="M230 100 V200"/><path d="M450 0 V200"/></g>
                      <path class="m-road" stroke-width="12" d="M0 345 L520 250"/>
                      <path class="m-route" stroke-width="4" d="M230 150 V200 H310 V100 H450"/>
                      <!-- restaurant -->
                      <g transform="translate(230 150)"><circle class="m-pin-ring pulse" r="14"/><circle class="m-ink" r="11"/><path d="M-4 -4 V4 M-1 -4 V4 M3 -4 C1 -2 1 1 3 2 V4" stroke="var(--bg)" stroke-width="1.5" fill="none" stroke-linecap="round"/></g>
                      <!-- drivers -->
                      <g transform="translate(450 100)"><circle class="m-pin" r="13"/><text class="m-label-fg" text-anchor="middle" dy="3.5">MA</text></g>
                      <g transform="translate(140 60)"><circle class="m-surface" r="13" stroke="var(--accent)" stroke-width="2"/><text class="m-label" text-anchor="middle" dy="3.5">DJ</text></g>
                      <g transform="translate(60 200)"><circle class="m-surface" r="13" stroke="var(--accent)" stroke-width="2"/><text class="m-label" text-anchor="middle" dy="3.5">SK</text></g>
                      <g transform="translate(380 200)"><circle class="m-surface" r="13" stroke="var(--accent)" stroke-width="2"/><text class="m-label" text-anchor="middle" dy="3.5">RT</text></g>
                      <g transform="translate(310 260)"><circle class="m-surface" r="13" stroke="var(--accent)" stroke-width="2"/><text class="m-label" text-anchor="middle" dy="3.5">AL</text></g>
                      <g transform="translate(190 100)"><circle class="m-surface" r="13" stroke="var(--accent)" stroke-width="2"/><text class="m-label" text-anchor="middle" dy="3.5">PN</text></g>
                      <!-- tooltip -->
                      <g transform="translate(330 46)"><rect class="m-surface" width="150" height="38" rx="10" stroke="var(--line)"/><text class="m-label" x="12" y="16">Marcus · #4471</text><text x="12" y="30" style="fill:var(--muted);font:500 9.5px Figtree,system-ui,sans-serif">0.8 mi away · 4 min</text></g>
                    </svg>
                    <div class="absolute left-3 bottom-3 rounded-full bg-o-surface border border-o-line px-3 py-1 text-[11px] font-semibold flex items-center gap-1.5"><span class="w-2 h-2 rounded-full bg-o-accent"></span>6 drivers online</div>
                  </div>
                </div>
              </div>
            </div>
          </div>

          <!-- Scene 2: tracking -->
          <div class="max-w-7xl mx-auto grid lg:grid-cols-[1.2fr_0.8fr] gap-12 lg:gap-16 items-center py-20 lg:py-32 border-b border-o-line">
            <div class="order-2 lg:order-1 flex justify-center min-w-0">
              <div id="track-phone" phx-hook=".HomePage" phx-update="ignore" class="phone w-[290px] sm:w-[320px] max-w-full">
                <div class="phone-screen aspect-[9/19.2]">
                  <svg viewBox="0 0 300 640" class="absolute inset-0 w-full h-full" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
                    <rect class="m-bg" width="300" height="640"/>
                    <rect class="m-park" x="170" y="120" width="110" height="90" rx="10"/>
                    <g class="m-block">
                      <rect x="10" y="60" width="70" height="90" rx="6"/><rect x="95" y="60" width="60" height="90" rx="6"/>
                      <rect x="10" y="170" width="145" height="80" rx="6"/><rect x="170" y="230" width="120" height="60" rx="6"/>
                      <rect x="10" y="270" width="70" height="90" rx="6"/><rect x="95" y="270" width="60" height="90" rx="6"/><rect x="170" y="310" width="120" height="70" rx="6"/>
                      <rect x="10" y="380" width="145" height="70" rx="6"/><rect x="170" y="400" width="120" height="60" rx="6"/>
                    </g>
                    <g class="m-road" stroke-width="9"><path d="M0 160 H300"/><path d="M0 260 H300"/><path d="M0 370 H300"/><path d="M88 0 V470"/><path d="M162 0 V470"/></g>
                    <path class="m-route-ghost" stroke-width="6" d="M88 110 V260 H162 V370 H240"/>
                    <path id="trackPath" class="m-route" stroke-width="6" d="M88 110 V260 H162 V370 H240"/>
                    <!-- home -->
                    <g transform="translate(240 370)"><circle class="m-pin-ring pulse" r="16"/><circle class="m-ink" r="12"/><path d="M-5 1 L0 -4 L5 1 V5 H-5Z" fill="var(--bg)"/></g>
                    <!-- driver -->
                    <g id="car"><circle class="m-pin" r="13"/><path d="M-5 2 h10 v-3 l-2 -3 h-6 l-2 3z" class="m-fg"/></g>
                  </svg>
                  <!-- status bar -->
                  <div class="absolute top-0 inset-x-0 flex justify-between items-center px-7 pt-3 text-[11px] font-semibold text-o-ink"><span class="tnum">7:42</span><span class="w-20 h-5 rounded-full bg-black/90"></span><span>5G</span></div>
                  <!-- bottom sheet -->
                  <div class="absolute bottom-0 inset-x-0 bg-o-surface rounded-t-[28px] px-5 pt-3 pb-6 shadow-[0_-12px_30px_-12px_var(--shadow)]">
                    <div class="mx-auto w-10 h-1 rounded-full bg-o-line"></div>
                    <div class="flex items-baseline justify-between mt-3">
                      <div class="font-o-display font-bold text-[22px] leading-none">Arriving in <span id="eta" class="tnum">6</span> min</div>
                    </div>
                    <div class="text-[12px] text-o-muted mt-1">Ben's Pho House · Order #4471</div>
                    <div class="grid grid-cols-4 gap-1.5 mt-3"><span class="h-1.5 rounded-full bg-o-accent"></span><span class="h-1.5 rounded-full bg-o-accent"></span><span class="h-1.5 rounded-full bg-o-accent"></span><span class="h-1.5 rounded-full bg-o-line"></span></div>
                    <div class="flex items-center gap-3 mt-4">
                      <span class="w-10 h-10 rounded-full bg-o-tint text-o-accentink font-o-display font-bold grid place-items-center">M</span>
                      <div class="flex-1 min-w-0"><div class="text-[13px] font-semibold">Marcus</div><div class="text-[11px] text-o-muted">Gray Prius · keeps 100% of your tip</div></div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
            <div class="order-1 lg:order-2 min-w-0">
              <p class="eyebrow text-o-accentink">For customers</p>
              <h3 class="font-o-display font-bold text-[40px] sm:text-[56px] leading-[1.02] tracking-[-0.02em] mt-5">Watch it come to your door.</h3>
              <p class="text-lg leading-[1.8] text-o-muted mt-6 max-w-md">Live tracking from the kitchen to your street. You see your driver, your time, and exactly where your money goes.</p>
            </div>
          </div>

                  </section>

        <!-- HONEST RECEIPT -->
        <section id="receipt" class="px-4 sm:px-6 border-b border-o-line">
          <div class="max-w-7xl mx-auto pt-20 lg:pt-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">The honest receipt</h2>
            <p class="text-[24px] sm:text-[34px] leading-[1.4] tracking-[-0.01em] max-w-[900px]">Same meal. Two receipts. A $30 meal from a neighborhood restaurant, ordered two ways.</p>
          </div>
          <div class="max-w-7xl mx-auto pb-20 lg:pb-32">
            <div class="mt-14 grid md:grid-cols-2 gap-8 lg:gap-14 max-w-5xl">
              <div class="ticket rounded-b-2xl px-7 sm:px-9 pt-10 pb-8 font-o-mono text-[14px]">
                <div class="text-center font-semibold tracking-[0.2em] text-o-muted">TYPICAL DELIVERY APP</div>
                <div class="text-center text-[11px] text-o-muted mt-1">Example</div>
                <div class="perf my-6"></div>
                <div class="grid gap-3 tnum">
                  <div class="flex justify-between gap-3"><span>Food (app menu prices)</span><span>$34.50</span></div>
                  <div class="flex justify-between gap-3 text-o-hot"><span class="pl-4">incl. menu markup</span><span>+$4.50</span></div>
                  <div class="flex justify-between gap-3 text-o-hot"><span>Service fee (15%)</span><span>$5.18</span></div>
                  <div class="flex justify-between gap-3"><span>Delivery fee</span><span>$2.99</span></div>
                </div>
                <div class="perf my-6"></div>
                <div class="flex justify-between font-semibold text-lg tnum"><span>Total before tip</span><span>$42.67</span></div>
                <p class="font-o-body text-[13px] text-o-muted mt-5">Restaurant also pays up to 30% commission.</p>
              </div>
              <div class="ticket rounded-b-2xl px-7 sm:px-9 pt-10 pb-8 font-o-mono text-[14px]" style="box-shadow: 0 0 0 2px var(--accent), 0 40px 70px -45px var(--shadow)">
                <div class="text-center font-semibold tracking-[0.2em]"><span class="uppercase"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></span></div>
                <div class="text-center text-[11px] text-o-muted mt-1">Example</div>
                <div class="perf my-6"></div>
                <div class="grid gap-3 tnum">
                  <div class="flex justify-between gap-3"><span>Food (in-store prices)</span><span>$30.00</span></div>
                  <div class="flex justify-between gap-3 text-o-accentink"><span class="pl-4">menu markup</span><span>$0.00</span></div>
                  <div class="flex justify-between gap-3 text-o-accentink"><span>Service fee (flat)</span><span>$1.00</span></div>
                  <div class="flex justify-between gap-3"><span>Delivery fee · 100% to driver</span><span>$4.99</span></div>
                </div>
                <div class="perf my-6"></div>
                <div class="flex justify-between font-semibold text-lg tnum"><span>Total before tip</span><span class="text-o-accentink">$35.99</span></div>
                <p class="font-o-body text-[13px] text-o-muted mt-5">Restaurant pays 0% commission.</p>
              </div>
            </div>
            <p class="text-[13px] text-o-muted mt-8 max-w-3xl">Example numbers for illustration. Big app fees, markups and delivery fees vary by restaurant, plan, time and city. {@company} delivery fees are set by distance.</p>
          </div>
        </section>
        <!-- MAKE THE SHIFT -->
        <section id="shift" class="px-4 sm:px-6 border-b border-o-line">
          <div class="max-w-7xl mx-auto py-20 lg:py-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">Make the shift</h2>
            <div class="min-w-0">
              <p class="font-o-display font-bold text-[40px] sm:text-[64px] lg:text-[80px] leading-[1.02] tracking-[-0.03em] max-w-[1000px]">Pay the driver. <span class="text-o-accentink">Not the billionaires.</span></p>
              <div class="mt-12 grid gap-10 max-w-2xl">
                <div>
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">Same drivers. Same food. Better hands.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">Many of our drivers also drive for DoorDash and Uber Eats. The difference is where your money goes.</p>
                </div>
                <div>
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">100% transparent.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">Your receipt shows every dollar: the food at the restaurant's price, our $1, and the delivery fee and tip, which go 100% to your driver. Nothing hidden.</p>
                </div>
                <div>
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">No markups means more left for the tip.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">When the menu isn't marked up, you have more left over to tip the person who brought your food.</p>
                </div>
                <div>
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">Have you noticed the big apps never compete on price?</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">When two companies control most of food delivery, they don't have to. Drones are coming, and they'll make delivery cheaper for them. Do you think they'll charge you less? Without one more real competitor, they never will. That's us. We need your support.</p>
                </div>
                <div>
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">Keep your money in your neighborhood, not in Silicon Valley.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">Their greed has no bottom. We're a small team. We don't need billions. A dollar an order is enough.</p>
                </div>
                <div id="request">
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">Call your favorite restaurant.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-3">Tell them to join {@company} and stop paying up to 30% to the apps. They'll thank you.</p>
                  <p class="text-lg leading-[1.8] text-o-muted mt-6">Next time you eat out, tell the owner or manager. Just say:</p>
                  <p id="owner-script" class="mt-3 border-l-4 border-o-accent pl-5 font-o-display font-bold text-2xl leading-snug">"Have you heard of {@company}? Zero commission. You should check it out."</p>

                  <p :if={@request_sent} id="request-thanks" class="mt-8 rounded-2xl bg-o-tint px-5 py-4 text-lg font-semibold">
                    Thanks! We'll let them know their customers are asking.
                  </p>

                  <button
                    :if={!@request_sent and !@request_open}
                    id="request-link"
                    type="button"
                    phx-click="open_request"
                    class="cursor-pointer mt-6 text-sm text-o-muted underline underline-offset-4 hover:text-o-ink"
                  >
                    Rather we reach out? Tell us the restaurant.
                  </button>

                  <.form
                    :if={!@request_sent and @request_open}
                    for={@request_form}
                    id="request-form"
                    phx-submit="request_restaurant"
                    class="mt-8 grid gap-4 max-w-md rounded-2xl border border-o-line bg-o-surface p-5 sm:p-6"
                  >
                    <div>
                      <label for="request_restaurant" class="text-sm font-semibold">Restaurant name</label>
                      <input id="request_restaurant" name="request[restaurant]" value={@request_form[:restaurant].value} maxlength="60" required
                        placeholder="Ben's Pho House" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
                    </div>
                    <div>
                      <label for="request_zip" class="text-sm font-semibold">Zip code</label>
                      <input id="request_zip" name="request[zip]" value={@request_form[:zip].value} inputmode="numeric" maxlength="5" required
                        placeholder="20003" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono tnum" />
                    </div>
                    <div>
                      <label for="request_contact" class="text-sm font-semibold">Phone or email <span class="font-normal text-o-muted">(optional)</span></label>
                      <input id="request_contact" name="request[contact]" value={@request_form[:contact].value} maxlength="160"
                        placeholder="(202) 555-0147" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
                      <p class="text-xs text-o-muted mt-1">We'll tell you when they join.</p>
                    </div>
                    <%!-- Honeypot: hidden from people, bots fill it. --%>
                    <div class="hidden" aria-hidden="true">
                      <label for="request_website">Website</label>
                      <input id="request_website" name="request[website]" value="" tabindex="-1" autocomplete="off" />
                    </div>
                    <p :if={@request_error} id="request-error" class="text-sm text-o-hot">{@request_error}</p>
                    <button type="submit" phx-disable-with="Sending..." class="cursor-pointer rounded-full bg-o-accent text-o-accentfg font-semibold py-3">
                      Send request
                    </button>
                  </.form>
                </div>
                <%!-- Posts customers choose to share. Never post these ourselves under fake names (fake
                     reviews). If posting is ever rewarded (credit, free delivery), the posts must say #ad (FTC). --%>
                <div id="spread">
                  <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug">Help spread the word</p>
                  <div class="mt-5 grid gap-4">
                    <div
                      :for={{post, i} <- Enum.with_index(@share_posts, 1)}
                      id={"share-post-#{i}"}
                      phx-hook=".SharePost"
                      phx-update="ignore"
                      data-text={post}
                      class="share-post rounded-2xl border border-o-line bg-o-surface p-5"
                    >
                      <label for={"share-text-#{i}"} class="text-sm text-o-muted">Edit it to make it yours, then share.</label>
                      <textarea
                        id={"share-text-#{i}"}
                        data-text-input
                        rows="3"
                        maxlength="280"
                        class="mt-2 block w-full resize-none rounded-xl border border-o-line bg-o-bg p-3 text-[17px] leading-[1.7] text-o-ink focus:border-o-accent focus:ring-0"
                      >{post}</textarea>
                      <div class="mt-4 flex flex-wrap gap-2 text-sm font-semibold">
                        <button type="button" data-share class="cursor-pointer hidden rounded-full bg-o-accent text-o-accentfg px-4 py-2">Share</button>
                        <button type="button" data-copy class="cursor-pointer rounded-full border border-o-line px-4 py-2">Copy</button>
                        <a href={"https://twitter.com/intent/tweet?" <> URI.encode_query(%{"text" => post})} target="_blank" rel="noopener noreferrer"
                          data-x class="cursor-pointer rounded-full border border-o-line px-4 py-2">X</a>
                        <a href={"https://www.facebook.com/sharer/sharer.php?" <> URI.encode_query(%{"u" => @site_url})} target="_blank" rel="noopener noreferrer"
                          data-copy-first="Text copied, paste it in" class="cursor-pointer rounded-full border border-o-line px-4 py-2">Facebook</a>
                        <a href="https://www.tiktok.com/upload" target="_blank" rel="noopener noreferrer"
                          data-copy-first="Text copied, paste it in" class="cursor-pointer rounded-full border border-o-line px-4 py-2">TikTok</a>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </section>

        <!-- FOUNDING -->
        <section id="founding" class="px-4 sm:px-6">
          <div class="max-w-7xl mx-auto py-20 lg:py-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">Now</h2>
            <div class="min-w-0">
              <p class="font-o-display font-bold text-[40px] sm:text-[64px] lg:text-[80px] leading-[1.02] tracking-[-0.03em] max-w-[1000px]">No reviews yet. We're just getting started, and we're looking for our first restaurants.</p>
              <p class="text-lg sm:text-xl leading-[1.8] text-o-muted mt-10 max-w-2xl">Every zip code has 15 founding seats. The first seats cost the least, and the price goes up as they fill. Whatever you lock in stays yours for life, written into your contract.</p>
              <div class="mt-12 grid grid-cols-2 lg:grid-cols-4 border-y border-o-line divide-x divide-[var(--line)] max-w-4xl">
                <div class="py-6 pr-6"><div class="font-o-mono text-xs text-o-muted">Seats 1–5</div><div class="font-o-display font-bold text-4xl sm:text-5xl text-o-accentink mt-2">0%</div><div class="text-sm text-o-muted mt-1">for life</div></div>
                <div class="py-6 px-6"><div class="font-o-mono text-xs text-o-muted">Seats 6–10</div><div class="font-o-display font-bold text-4xl sm:text-5xl mt-2 tnum">25¢</div><div class="text-sm text-o-muted mt-1">per order, for life</div></div>
                <div class="py-6 px-6 border-t lg:border-t-0 border-o-line"><div class="font-o-mono text-xs text-o-muted">Seats 11–15</div><div class="font-o-display font-bold text-4xl sm:text-5xl mt-2 tnum">50¢</div><div class="text-sm text-o-muted mt-1">per order, for life</div></div>
                <div class="py-6 px-6 border-t lg:border-t-0 border-o-line"><div class="font-o-mono text-xs text-o-muted">After that</div><div class="font-o-display font-bold text-4xl sm:text-5xl mt-2 tnum">≤ $1</div><div class="text-sm text-o-muted mt-1">never more</div></div>
              </div>
              <p class="font-o-display font-bold text-2xl sm:text-3xl leading-snug mt-12 max-w-3xl">Don't wait. Every month you wait, the big apps keep about <span class="text-o-accentink tnum">$4,763</span> of your money.</p>
              <p class="text-sm text-o-muted mt-2">Example: 20 orders a day, $30 average, 30% commission.</p>
              <p class="text-lg leading-[1.8] text-o-muted mt-10 max-w-2xl"><span class="text-o-ink font-semibold">Claiming your seat is step one. Earning it is step two.</span> Within 30 days, get 5 active drivers, bring in one restaurant near you, and finish your first 10 deliveries.</p>
              <div class="mt-12 flex flex-wrap gap-4">
                <a href={~p"/owner"} class="cursor-pointer rounded-full bg-o-accent text-o-accentfg font-semibold px-7 py-4 text-lg">See founding seats</a>
                <a href={~p"/contact"} class="cursor-pointer rounded-full border border-o-line bg-o-surface font-semibold px-7 py-4 text-lg">Talk to Jay</a>
              </div>
            </div>
          </div>
        </section>

        <!-- RALLY -->
        <section id="rally" class="bg-o-night text-o-nightfg px-4 sm:px-6">
          <div class="max-w-7xl mx-auto py-24 lg:py-40 grid lg:grid-cols-[1.3fr_1fr] gap-14 items-end">
            <div>
              <p class="eyebrow text-o-nightaccent">Wanted: one owner per block</p>
              <h2 class="font-o-display font-bold text-[44px] sm:text-[72px] lg:text-[88px] leading-[1] tracking-[-0.03em] mt-8">Are you the owner everyone on the block calls?</h2>
            </div>
            <div>
              <p class="text-lg sm:text-xl leading-[1.8] text-o-nightmuted">This is a movement, and every movement starts with one person. If other owners listen when you talk, bring five of them with you. One restaurant can't change delivery. A block of them can.</p>
              <p class="text-lg sm:text-xl leading-[1.8] mt-6">Zone leaders get our best deal, for life, and a direct line to Jay.</p>
              <a href={~p"/owner"} class="cursor-pointer arrow-link mt-10 inline-flex items-center gap-4 border-t-2 border-o-nightfg pt-4 w-[280px] justify-between text-2xl font-light">Lead your block <span class="arr">→</span></a>
            </div>
          </div>
        </section>

        <!-- FAQ -->
        <section id="faq" class="px-4 sm:px-6">
          <div class="max-w-7xl mx-auto py-20 lg:py-36 grid lg:grid-cols-[0.22fr_0.78fr] gap-10">
            <h2 class="font-o-display text-[30px] sm:text-[34px] font-medium">FAQ</h2>
            <div class="flex flex-col divide-y divide-[var(--line)] border-y border-o-line max-w-4xl">
              <details class="py-6" open><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">What does {@company} cost me as a customer?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">A flat $1 service fee per order, plus a delivery fee that goes 100% to your driver. Tipping is up to you, and every cent of the tip goes to the driver too.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Are menu prices marked up?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">We ask every restaurant to keep its in-store prices. Restaurants pay us no commission, so they have no reason to mark up. Look for the "In-store prices" badge.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">What does it cost restaurants?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">0% commission. Restaurants only pay card processing, like any card sale in their store. Full details are on the owner page.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">How do drivers get paid?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">We set delivery pay by distance and time. Drivers keep 100% of the delivery fee and 100% of tips.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Where do you operate?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">Anywhere restaurants come together. Your area goes live once enough restaurants close to each other have joined. Invite the owners around you with your link, and you can launch your block.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Do you take catering orders?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">Yes. Catering orders work the same way: 0% commission for the restaurant.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">So how does {@company} make money?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">The $1 service fee. That's our whole cut. We keep the company small and the software efficient, so a dollar an order is enough.</p></details>
            </div>
          </div>
        </section>
      </main>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".HomePage">
      export default {
        mounted() {
          // Drive the car along the route in the phone mockup, and count the ETA down.
          const root = this.el;
          const path = root.querySelector('#trackPath');
          const car = root.querySelector('#car');
          const eta = root.querySelector('#eta');
          if (!path || !car) return;
          const len = path.getTotalLength();
          const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
          const place = t => { const p = path.getPointAtLength(len * t); car.setAttribute('transform', `translate(${p.x} ${p.y})`); };
          const trimRoute = t => { path.style.strokeDasharray = len; path.style.strokeDashoffset = -len * t; };
          if (still) { place(0.55); trimRoute(0.55); eta.textContent = 3; return; }
          const DURATION = 14000; let start = null;
          const frame = ts => {
            if (start === null) start = ts;
            const t = ((ts - start) % DURATION) / DURATION;
            const eased = t < 0.92 ? t / 0.92 : 1;
            place(eased); trimRoute(eased);
            eta.textContent = Math.max(1, Math.ceil(6 * (1 - eased)));
            this.raf = requestAnimationFrame(frame);
          };
          this.raf = requestAnimationFrame(frame);
        },
        destroyed() {
          this.raf && cancelAnimationFrame(this.raf);
        }
      }
    </script>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".SharePost">
      export default {
        mounted() {
          // One post card: an editable text box, Share (phone share menu, only where the browser has one),
          // Copy, X, and Facebook / TikTok links that copy the text first (they can't be pre-filled).
          // Every button uses what is in the box right now, so the customer's edits are what goes out.
          const el = this.el, input = el.querySelector('[data-text-input]'), x = el.querySelector('[data-x]');
          const text = () => input.value.trim() || el.dataset.text;
          const grow = () => { input.style.height = 'auto'; input.style.height = input.scrollHeight + 'px'; };
          input.addEventListener('input', () => {
            grow();
            x.href = 'https://twitter.com/intent/tweet?' + new URLSearchParams({ text: text() });
          });
          grow();
          const copy = () => navigator.clipboard ? navigator.clipboard.writeText(text()).then(() => true, () => false) : Promise.resolve(false);
          const flash = (btn, msg) => {
            btn.dataset.label = btn.dataset.label || btn.textContent;
            btn.textContent = msg;
            clearTimeout(btn._t);
            btn._t = setTimeout(() => { btn.textContent = btn.dataset.label; }, 2500);
          };
          const share = el.querySelector('[data-share]');
          if (navigator.share) {
            share.classList.remove('hidden');
            share.addEventListener('click', () => navigator.share({ text: text() }).catch(() => {}));
          }
          const copyBtn = el.querySelector('[data-copy]');
          copyBtn.addEventListener('click', () => copy().then(ok => flash(copyBtn, ok ? 'Copied' : 'Copy failed')));
          el.querySelectorAll('[data-copy-first]').forEach(a => a.addEventListener('click', () => {
            copy().then(ok => ok && flash(a, a.dataset.copyFirst));
          }));
        }
      }
    </script>
    """
  end

  @impl true
  # def handle_event("toggle_cart", _params, socket) do
  #   {:noreply, assign(socket, cart_open: !socket.assigns.cart_open)}
  # end

  def handle_event("toggle_cart", _params, socket) do
    new_state = !socket.assigns[:cart_open]

    send_update(UdoWeb.CartComponent,
      id: "cart-sidebar",
      open: new_state,
      current_user_id: socket.assigns[:current_user] && socket.assigns.current_user.id,
      active_brand_id: socket.assigns[:brand_id]
    )

    {:noreply, assign(socket, cart_open: new_state)}
  end

  @impl true
  def handle_event("close_cart", _params, socket) do
    {:noreply, assign(socket, cart_open: false)}
  end

  def handle_event("open_request", _params, socket) do
    {:noreply, assign(socket, request_open: true)}
  end

  def handle_event("request_restaurant", %{"request" => params}, socket) do
    params = Map.new(@empty_request, fn {k, _} -> {k, String.trim(params[k] || "")} end)
    socket = assign(socket, request_form: to_form(params, as: :request))

    # Honeypot filled: a bot. Act sent, save nothing.
    if params["website"] != "" do
      {:noreply, assign(socket, request_sent: true, request_error: nil)}
    else
      case Udo.Leads.request_restaurant(%{
             restaurant: params["restaurant"],
             zip: params["zip"],
             contact: params["contact"],
             ip: socket.assigns.ip
           }) do
        {:ok, _lead} ->
          {:noreply, assign(socket, request_sent: true, request_error: nil)}

        {:error, :invalid, message} ->
          {:noreply, assign(socket, request_error: message)}

        {:error, :limited} ->
          {:noreply, assign(socket, request_error: "Too many requests. Please try again in a few minutes.")}

        {:error, :unavailable} ->
          {:noreply, assign(socket, request_error: "Couldn't send right now. Please try again later.")}
      end
    end
  end



  @impl true
    def handle_info({:address_selected, address}, socket) do
      {:noreply,
      socket
      |> assign(:current_address, address.display)
      |> assign(:show_address_modal, false)}
    end


    @impl true
    def handle_info({:cart_updated, _brand_id}, socket) do
      user_id = socket.assigns.current_user && socket.assigns.current_user.id
      cart_count = (user_id && Udo.Carts.total_count(user_id)) || 0

      # Tell header to refresh its badge count
      send_update(UdoWeb.HeaderComponent, id: "global-header", refresh: true)

      {:noreply, assign(socket, cart_count: cart_count)}
    end

end
