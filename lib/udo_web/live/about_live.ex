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

    <script :type={Phoenix.LiveView.ColocatedHook} name=".OwnerPage">
      export default {
        mounted() {
          const root = this.el;
          const hook = this;
          const $ = (s) => root.querySelector(s);
          const company = root.dataset.company;
          const esc = (s) => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
          const input = 'mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5';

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
