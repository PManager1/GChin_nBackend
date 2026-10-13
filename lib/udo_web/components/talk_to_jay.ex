defmodule UdoWeb.TalkToJay do
  @moduledoc """
  The "Talk to Jay" widget: a floating button that asks for name and phone, then
  shows a 3-minute "Jay will call you" countdown. Design from testPages/contact-2.html.

  Which pages show it is picked on /a/sitesettings (Chat Functionality), saved as
  route patterns in Udo.SiteVariables ("talk_to_jay_pages"). `on_mount/4` (in the router's
  live_session) notes each page's route; the app layout renders `talk_to_jay/1` when
  `on_page?/1` says so. A page may set `talk_to_jay_kind: "restaurant"` (or "driver",
  "customer"; default "other"): that's the lead's kind.

  Sends to POST /api/v1/talk-to-jay (UdoWeb.Api.TalkToJayController → Udo.Leads),
  which saves a lead and texts the admin phone. Hidden when no admin phone is set
  (/a/sitesettings → Chat Functionality). When this hour's requests are used up,
  it shows the Contact Us phone/email instead of the form.
  """
  use Phoenix.Component

  alias Udo.SiteVariables

  @doc "live_session hook: assigns `talk_to_jay_route` (\"/store/:id\" for /store/42) on every page."
  def on_mount(:default, _params, _session, socket) do
    {:cont,
     Phoenix.LiveView.attach_hook(socket, :talk_to_jay_route, :handle_params, fn _params,
                                                                                 uri,
                                                                                 socket ->
       {:cont, assign(socket, :talk_to_jay_route, route_of(uri))}
     end)}
  end

  defp route_of(uri) do
    %URI{path: path, host: host} = URI.parse(uri)

    case Phoenix.Router.route_info(UdoWeb.Router, "GET", path || "/", host) do
      %{route: route} -> route
      _ -> nil
    end
  end

  @doc "True when the button should show on the page with this route pattern."
  def on_page?(nil), do: false
  def on_page?(route), do: route in SiteVariables.talk_to_jay_pages()

  @doc """
  Pages the admin can pick: every site page (the app's live routes, not /a).
  `[{route, label}]`, like `{"/store/:id", "/store/… (every store page)"}`.
  """
  def page_choices do
    for %{
          path: path,
          metadata: %{phoenix_live_view: {_view, _action, _opts, %{name: :authenticated_access}}}
        } <-
          UdoWeb.Router.__routes__(),
        # "/a" exactly or "/a/...": a plain "/a" prefix would also catch /about.
        path != "/a" and not String.starts_with?(path, "/a/"),
        uniq: true do
      {path, choice_label(path)}
    end
  end

  defp choice_label(path) do
    if String.contains?(path, ":") do
      pretty = String.replace(path, ~r/:\w+/, "…")
      "#{pretty} (every #{path |> String.split("/", trim: true) |> hd()} page)"
    else
      path
    end
  end

  attr :kind, :string, default: "other"

  def talk_to_jay(assigns) do
    assigns =
      assign(assigns,
        admin_phone: SiteVariables.admin_phone(),
        contact: SiteVariables.contact(),
        hours: SiteVariables.callback_hours(),
        capped: Udo.Leads.texts_capped?()
      )

    ~H"""
    <div
      :if={@admin_phone}
      id="talk-to-jay"
      phx-hook=".TalkToJay"
      phx-update="ignore"
      data-kind={@kind}
      data-hours={@hours}
    >
      <style>
        #talk-to-jay {
          --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
          --accent: #1E6E47; --accent-fg: #FFFFFF; --hot: #D9482B; --tint: #E3EEE6; --shadow: rgba(21,33,27,.18);
        }
        [data-theme="dark"] #talk-to-jay {
          --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
          --accent: #4CC08A; --accent-fg: #0C1510; --hot: #FF7A5C; --tint: #1F3328; --shadow: rgba(0,0,0,.45);
        }
        #ttj-launch { position: fixed; right: max(16px, env(safe-area-inset-right, 0px)); bottom: max(16px, env(safe-area-inset-bottom, 0px)); z-index: 50;
          display: inline-flex; align-items: center; gap: .6rem; padding: .85rem 1.25rem; border-radius: 999px; border: 0; cursor: pointer;
          background: var(--accent); color: var(--accent-fg); font: 600 15px Figtree, system-ui, sans-serif;
          box-shadow: 0 14px 30px -10px var(--shadow); transition: transform .2s; }
        #ttj-launch:hover { transform: translateY(-2px); }
        #ttj-launch .dot { width: 9px; height: 9px; border-radius: 50%; background: var(--accent-fg); animation: ttjpulse 1.6s ease-in-out infinite; }
        @keyframes ttjpulse { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
        #ttj-panel { position: fixed; right: max(16px, env(safe-area-inset-right, 0px)); bottom: calc(max(16px, env(safe-area-inset-bottom, 0px)) + 62px); z-index: 50;
          width: min(360px, calc(100vw - 32px)); background: var(--surface); color: var(--ink); border: 1px solid var(--line); border-radius: 24px;
          box-shadow: 0 30px 60px -25px var(--shadow); overflow: hidden; font-family: Figtree, system-ui, sans-serif;
          transform-origin: bottom right; animation: ttjrise .25s cubic-bezier(.2,.8,.2,1); }
        #talk-to-jay [hidden] { display: none !important; }
        @keyframes ttjrise { from { transform: translateY(10px) scale(.97); opacity: 0 } to { transform: none; opacity: 1 } }
        @media (prefers-reduced-motion: reduce) { #ttj-panel, #ttj-launch .dot { animation: none; } }
        #talk-to-jay .ttj-head { display: flex; align-items: center; gap: .75rem; padding: 1rem 1.25rem; background: var(--tint); border-bottom: 1px solid var(--line); }
        #talk-to-jay .ttj-av { width: 38px; height: 38px; border-radius: 50%; background: var(--accent); color: var(--accent-fg); display: grid; place-items: center; font: 800 16px "Bricolage Grotesque", sans-serif; }
        #talk-to-jay .ttj-head b { display: block; font: 700 16px "Bricolage Grotesque", sans-serif; }
        #talk-to-jay .ttj-head small { color: var(--muted); font-size: 13px; }
        #talk-to-jay .ttj-x { margin-left: auto; background: none; border: 0; color: var(--muted); font-size: 22px; line-height: 1; cursor: pointer; padding: 4px 8px; }
        #talk-to-jay .ttj-body { padding: 1.25rem; display: grid; gap: 1rem; }
        #talk-to-jay .ttj-body label { font-size: 13px; font-weight: 600; }
        #talk-to-jay .ttj-in { width: 100%; box-sizing: border-box; margin-top: .25rem; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; color: var(--ink); padding: .6rem 0; font: 16px Figtree, system-ui, sans-serif; border-radius: 0; box-shadow: none; }
        #talk-to-jay .ttj-in:focus { outline: none; border-bottom-color: var(--accent); }
        #talk-to-jay .ttj-btn { border: 0; cursor: pointer; border-radius: 999px; padding: .85rem 1.25rem; background: var(--accent); color: var(--accent-fg); font: 600 15px Figtree, system-ui, sans-serif; }
        #talk-to-jay .ttj-btn:disabled { opacity: .6; cursor: wait; }
        #talk-to-jay .ttj-err { color: var(--hot); font-size: 13px; margin: 0; }
        #talk-to-jay .ttj-ring { position: relative; width: 150px; height: 150px; margin: .25rem auto; }
        #talk-to-jay .ttj-ring svg { transform: rotate(-90deg); }
        #talk-to-jay .ttj-ring .t { position: absolute; inset: 0; display: grid; place-items: center; font: 800 34px "JetBrains Mono", ui-monospace, monospace; font-variant-numeric: tabular-nums; }
        #talk-to-jay .ttj-center { text-align: center; }
        #talk-to-jay .ttj-center p { margin: 0; }
        #talk-to-jay .ttj-muted { color: var(--muted); font-size: 14px; }
        #talk-to-jay .ttj-link { background: none; border: 0; color: var(--accent); font: 600 13px Figtree, system-ui, sans-serif; cursor: pointer; }
        #talk-to-jay .ttj-contact a { color: var(--accent); font-weight: 600; }
        #talk-to-jay .ttj-hp { position: absolute; left: -9999px; width: 1px; height: 1px; overflow: hidden; }
        #ttj-launch:focus-visible, #ttj-panel :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      </style>

      <button
        id="ttj-launch"
        type="button"
        aria-haspopup="dialog"
        aria-expanded="false"
        aria-controls="ttj-panel"
      >
        <span class="dot"></span><span id="ttj-launch-label">Talk to Jay</span>
      </button>

      <div id="ttj-panel" role="dialog" aria-label="Request a call from Jay" hidden>
        <div class="ttj-head">
          <div class="ttj-av" aria-hidden="true">J</div>
          <div><b>Jay, founder</b><small>Usually calls within minutes</small></div>
          <button type="button" class="ttj-x" id="ttj-close" aria-label="Close">&times;</button>
        </div>

        <%!-- This hour's requests are used up: call or email instead. --%>
        <div :if={@capped} id="ttj-fallback" class="ttj-body ttj-center">
          <p>Jay is busy right now. Please call or email us.</p>
          <.contact_lines contact={@contact} />
        </div>

        <form :if={!@capped} id="ttj-form" class="ttj-body" novalidate>
          <div>
            <label for="ttj-name">Your name</label>
            <input
              id="ttj-name"
              class="ttj-in"
              autocomplete="name"
              maxlength="60"
              placeholder="Full name"
            />
          </div>
          <div>
            <label for="ttj-phone">Phone number</label>
            <input
              id="ttj-phone"
              class="ttj-in"
              type="tel"
              inputmode="tel"
              autocomplete="tel"
              placeholder="(202) 555-0147"
            />
          </div>
          <%!-- Honeypot: people never see it; autofill can't reach it. --%>
          <div class="ttj-hp" aria-hidden="true">
            <label for="ttj-website">Website</label>
            <input id="ttj-website" name="website" tabindex="-1" autocomplete="off" />
          </div>
          <p id="ttj-err" class="ttj-err" role="alert" hidden></p>
          <button id="ttj-submit" class="ttj-btn">Call me</button>
          <p class="ttj-muted ttj-center" style="margin:0">Jay will call you back at this number.</p>
        </form>

        <div id="ttj-wait" class="ttj-body ttj-center" hidden>
          <div id="ttj-countdown">
            <p class="ttj-muted">
              Thanks, <b class="ttj-who" style="color:var(--ink)"></b>. Jay will be calling you in
            </p>
            <div class="ttj-ring">
              <svg width="150" height="150" viewBox="0 0 150 150" aria-hidden="true">
                <circle cx="75" cy="75" r="66" fill="none" stroke="var(--line)" stroke-width="8" />
                <circle
                  id="ttj-arc"
                  cx="75"
                  cy="75"
                  r="66"
                  fill="none"
                  stroke="var(--accent)"
                  stroke-width="8"
                  stroke-linecap="round"
                  stroke-dasharray="414.7"
                  stroke-dashoffset="0"
                />
              </svg>
              <div class="t" id="ttj-time" role="timer" aria-live="off">3:00</div>
            </div>
            <p id="ttj-msg" class="ttj-muted">Keep your phone nearby.</p>
          </div>
          <%!-- Outside call-back hours: no countdown, just when Jay will call. --%>
          <p id="ttj-off" class="ttj-muted" hidden>
            Thanks, <b class="ttj-who" style="color:var(--ink)"></b>. Jay is off right now and will call you
            after <b id="ttj-off-from" style="color:var(--ink)"></b> DC time.
          </p>
          <div id="ttj-later" hidden>
            <p class="ttj-muted">Can't wait?</p>
            <.contact_lines contact={@contact} />
          </div>
          <button type="button" class="ttj-link" id="ttj-reset">Use a different number</button>
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".TalkToJay">
      export default {
        mounted() {
          const WAIT_MS = 3 * 60 * 1000, KEEP_MS = 15 * 60 * 1000, KEY = 'talk_to_jay';
          const BUSY = "Couldn't reach Jay. Please call or email us.";
          const root = this.el;
          const $ = id => root.querySelector('#' + id);
          const panel = $('ttj-panel'), launch = $('ttj-launch'), label = $('ttj-launch-label');
          const form = $('ttj-form'), wait = $('ttj-wait');
          let state = null, tick = null;

          // Call-back hours ("9-21", DC time). Empty = always.
          const hours = (root.dataset.hours || '').split('-').map(Number);
          const hasHours = hours.length === 2 && hours.every(n => !isNaN(n));
          const dcHour = () => Number(new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', hour: 'numeric', hourCycle: 'h23' }).format(new Date()));
          const inHours = () => !hasHours || (dcHour() >= hours[0] && dcHour() < hours[1]);
          const hourLabel = h => (h % 12 || 12) + (h < 12 || h === 24 ? ' AM' : ' PM');

          const load = () => { try { return JSON.parse(localStorage.getItem(KEY)); } catch { return null; } };
          const save = s => { try { s ? localStorage.setItem(KEY, JSON.stringify(s)) : localStorage.removeItem(KEY); } catch {} };
          const fmt = ms => { const s = Math.floor(Math.abs(ms) / 1000); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };

          const open = o => { panel.hidden = !o; launch.setAttribute('aria-expanded', o); if (o) { const f = state ? $('ttj-reset') : $('ttj-name'); f && f.focus(); } };
          launch.onclick = () => open(panel.hidden);
          $('ttj-close').onclick = () => { open(false); launch.focus(); };
          this.onKey = e => { if (e.key === 'Escape' && !panel.hidden) { open(false); launch.focus(); } };
          document.addEventListener('keydown', this.onKey);

          if (form) {
            $('ttj-phone').addEventListener('input', e => {
              const d = e.target.value.replace(/\D/g, '').replace(/^1(?=\d{10})/, '').slice(0, 10);
              e.target.value = d.length > 6 ? `(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}` : d.length > 3 ? `(${d.slice(0,3)}) ${d.slice(3)}` : d;
            });

            form.addEventListener('submit', async e => {
              e.preventDefault();
              const name = $('ttj-name').value.trim(), phone = $('ttj-phone').value.trim(), err = $('ttj-err'), btn = $('ttj-submit');
              const problem = !name ? 'Please add your name.' : phone.replace(/\D/g, '').length < 10 ? 'Please enter a 10-digit phone number.' : '';
              const fail = msg => { err.textContent = msg; err.hidden = false; };
              if (problem) return fail(problem);
              err.hidden = true;
              btn.disabled = true; btn.textContent = 'Sending…';

              // The timer starts only after the server says OK.
              const ctrl = new AbortController(), timeout = setTimeout(() => ctrl.abort(), 8000);
              try {
                const res = await fetch('/api/v1/talk-to-jay', {
                  method: 'POST', signal: ctrl.signal,
                  headers: { 'Content-Type': 'application/json', 'Accept': 'application/json' },
                  body: JSON.stringify({ name, phone, page: location.pathname, kind: root.dataset.kind, website: $('ttj-website').value })
                });
                const body = await res.json().catch(() => ({}));
                if (!res.ok) return fail(body.error || BUSY);
                const off = !inHours();
                state = { name, endAt: off ? Date.now() : Date.now() + WAIT_MS, off };
                save(state);
                show();
              } catch { fail(BUSY); }
              finally { clearTimeout(timeout); btn.disabled = false; btn.textContent = 'Call me'; }
            });
          }

          const fallback = $('ttj-fallback');
          const show = () => {
            if (form) form.hidden = true;
            if (fallback) fallback.hidden = true;
            wait.hidden = false;
            root.querySelectorAll('.ttj-who').forEach(el => el.textContent = state.name.split(' ')[0]);
            $('ttj-countdown').hidden = !!state.off;
            $('ttj-off').hidden = !state.off;
            if (state.off && hasHours) $('ttj-off-from').textContent = hourLabel(hours[0]);
            $('ttj-later').hidden = !state.off;
            label.textContent = state.off ? 'Jay will call you' : 'Jay is calling soon';
            clearInterval(tick); render(); tick = setInterval(render, 250);
          };

          const render = () => {
            const left = state.endAt - Date.now();
            // Forget the request 15 minutes after the countdown ends: back to the form.
            if (left < -KEEP_MS) return reset(false);
            if (state.off) return;
            const arc = $('ttj-arc'), t = $('ttj-time'), msg = $('ttj-msg');
            if (left > 0) {
              t.textContent = fmt(left);
              arc.style.strokeDashoffset = 414.7 * (1 - left / WAIT_MS);
              msg.textContent = 'Keep your phone nearby.';
            } else {
              t.textContent = '+' + fmt(left);
              arc.style.strokeDashoffset = 0;
              msg.textContent = left > -60000 ? 'Jay is dialing you now. Pick up!' : 'Still on it. Jay will reach you very shortly.';
              $('ttj-later').hidden = false;
            }
          };

          const reset = focus => {
            clearInterval(tick); state = null; save(null);
            wait.hidden = true; $('ttj-later').hidden = true;
            if (form) { form.reset(); form.hidden = false; }
            if (fallback) fallback.hidden = false;
            label.textContent = 'Talk to Jay';
            if (focus && form) $('ttj-name').focus();
          };
          $('ttj-reset').onclick = () => reset(true);

          this.stop = () => clearInterval(tick);
          state = load();
          if (state && state.endAt && state.name) show(); else state = null;
        },
        destroyed() {
          this.stop && this.stop();
          document.removeEventListener('keydown', this.onKey);
        }
      }
    </script>
    """
  end

  attr :contact, :map, required: true

  defp contact_lines(assigns) do
    ~H"""
    <p :if={@contact["contact_phone"]} class="ttj-contact">
      Call
      <a href={"tel:" <> String.replace(@contact["contact_phone"], ~r/[^\d+]/, "")}>{@contact[
        "contact_phone"
      ]}</a>
    </p>
    <p :if={@contact["contact_email"]} class="ttj-contact">
      Email <a href={"mailto:" <> @contact["contact_email"]}>{@contact["contact_email"]}</a>
    </p>
    """
  end
end
