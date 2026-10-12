defmodule UdoWeb.ContactLive do
  use UdoWeb, :live_view

  require Logger

  # /contact — design copied from testPages/contact.html (same way as OwnerLive).
  # Phone and email come from Udo.SiteVariables (set on /admin/site-variables).
  # They load after the page shows (assign_async): grey placeholders until then.
  # An empty value, or a failed load, hides that line.
  # The form emails the message to the site-variables contact email.
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #contact-page.

  @roles ["Restaurant owner", "Driver", "Customer", "Other"]
  @empty %{"name" => "", "reach" => "", "message" => "", "website" => ""}

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Contact us",
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       talk_to_jay: "other",
       roles: @roles,
       role: hd(@roles),
       sent: nil,
       error: nil,
       form: to_form(@empty, as: :contact)
     )
     |> assign_async(:contact, fn -> {:ok, %{contact: Udo.SiteVariables.contact()}} end),
     layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("pick_role", %{"role" => role}, socket) when role in @roles do
    {:noreply, assign(socket, role: role)}
  end

  def handle_event("send", %{"contact" => params}, socket) do
    params = Map.new(@empty, fn {k, _} -> {k, String.trim(params[k] || "")} end)
    socket = assign(socket, form: to_form(params, as: :contact))

    cond do
      params["name"] == "" ->
        {:noreply, assign(socket, error: "Add your name.")}

      params["reach"] == "" ->
        {:noreply, assign(socket, error: "Add an email or phone number so we can reply.")}

      params["message"] == "" ->
        {:noreply, assign(socket, error: "Write a short message.")}

      # Honeypot: people can't see this field, bots fill it. Act sent, send nothing.
      params["website"] != "" ->
        {:noreply, sent(socket, params)}

      true ->
        case send_contact_email(Map.put(params, "role", socket.assigns.role)) do
          :ok ->
            {:noreply, sent(socket, params)}

          :error ->
            {:noreply, assign(socket, error: "Couldn't send right now. Please email us instead.")}
        end
    end
  end

  def handle_event("again", _params, socket) do
    {:noreply, assign(socket, sent: nil, error: nil, form: to_form(@empty, as: :contact))}
  end

  # "Talk to Jay" button (bottom right): emails Jay a call-back request.
  # The hook starts the 3-minute countdown only after this replies ok.
  def handle_event("callback", params, socket) do
    name = String.trim(to_string(params["name"]))
    phone = String.trim(to_string(params["phone"]))

    reply =
      cond do
        name == "" ->
          %{error: "Please add your name."}

        String.length(String.replace(phone, ~r/\D/, "")) < 10 ->
          %{error: "Please enter a 10-digit phone number."}

        true ->
          case email_contact(
                 "Call request: #{String.slice(name, 0, 100)}",
                 "Please call back within 3 minutes.\n\nName: #{String.slice(name, 0, 100)}\nPhone: #{String.slice(phone, 0, 30)}\nFrom: /contact\n",
                 ""
               ) do
            :ok -> %{ok: true}
            :error -> %{error: "Couldn't send right now. Please text or email us instead."}
          end
      end

    {:reply, reply, socket}
  end

  defp sent(socket, %{"name" => name, "reach" => reach}) do
    first = name |> String.split() |> hd()
    assign(socket, sent: %{first_name: first, reach: reach}, error: nil)
  end

  defp send_contact_email(%{"role" => role, "name" => name, "reach" => reach, "message" => msg}) do
    email_contact(
      "Contact form: #{role} – #{name}",
      "I'm a: #{role}\nName: #{name}\nEmail or phone: #{reach}\n\n#{msg}\n",
      reach
    )
  end

  @doc """
  Emails `text` to the Contact Us email from /admin/site-variables. Also used by StoreClaimLive.
  `reply_to` is used when it looks like an email. Returns :ok or :error.
  Logs only that it failed: never the message or the phone number.
  """
  def email_contact(subject, text, reply_to) do
    case Udo.SiteVariables.contact()["contact_email"] do
      to when to in [nil, ""] ->
        Logger.warning("Contact email not sent: no contact email in site variables")
        :error

      to ->
        email = Swoosh.Email.new(to: to, from: to, subject: subject, text_body: text)
        email = if reply_to =~ "@", do: Swoosh.Email.reply_to(email, reply_to), else: email

        try do
          case Udo.Mailer.deliver(email) do
            {:ok, _} ->
              :ok

            {:error, _} ->
              Logger.warning("Contact email not sent: mailer error")
              :error
          end
        rescue
          _ ->
            Logger.warning("Contact email not sent: mailer raised")
            :error
        catch
          :exit, _ ->
            Logger.warning("Contact email not sent: mailer not running")
            :error
        end
    end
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
      #contact-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --hot: #D9482B; --tint: #E3EEE6;
        --shadow: rgba(21,33,27,.12);
      }
      [data-theme="dark"] #contact-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --hot: #FF7A5C; --tint: #1F3328;
        --shadow: rgba(0,0,0,.45); color-scheme: dark;
      }
      #contact-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #contact-page h1 { text-wrap: balance; }
      #contact-page .field { width: 100%; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; padding: .7rem 0; color: var(--ink); border-radius: 0; box-shadow: none; }
      #contact-page .field::placeholder { color: var(--muted); opacity: .7; }
      #contact-page .field:focus { outline: none; border-bottom-color: var(--accent); }
      #contact-page .pill[aria-checked="true"] { background: var(--ink); color: var(--bg); border-color: var(--ink); }
      #contact-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @keyframes contact-rise { from { transform: translateY(8px); opacity: 0 } to { transform: none; opacity: 1 } }
      #contact-page .rise { animation: contact-rise .4s cubic-bezier(.2,.8,.2,1); }
      @media (prefers-reduced-motion: reduce) { #contact-page .rise { animation: none; } }
    </style>

    <div id="contact-page">
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto py-6">
          <a href="#top" class="font-o-display font-extrabold text-2xl tracking-tight">{Udo.SiteVariables.company_name()}</a>
        </header>

        <main
          id="top"
          class="max-w-5xl mx-auto grid lg:grid-cols-[1fr_1.1fr] gap-12 lg:gap-20 items-start py-10 sm:py-16"
        >
          <!-- Left -->
          <section class="min-w-0 lg:sticky lg:top-10">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-5">Contact</p>
            <h1 class="font-o-display font-extrabold text-5xl sm:text-6xl leading-[1.02] tracking-tight">
              Talk to a<br />real person.
            </h1>
            <p class="mt-5 text-lg text-o-muted max-w-sm">
              Most messages are answered by Jay, the founder. Usually the same day.

              Jay fix - give them the option to hand over their phone number and I'll call them or they can call me direcly , ask them if they want me to call them now ?? On  my
              number.
            </p>

            <div id="contact-info">
              <.async_result
                :let={%{"contact_phone" => phone, "contact_email" => email}}
                assign={@contact}
              >
                <:loading>
                  <div id="contact-loading" class="mt-10 space-y-5" aria-busy="true">
                    <div class="h-6 w-56 rounded bg-o-tint animate-pulse"></div>
                    <div class="h-6 w-44 rounded bg-o-tint animate-pulse"></div>
                  </div>
                </:loading>
                <:failed></:failed>
                <dl :if={phone || email} class="mt-10 grid gap-5">
                  <div :if={email}>
                    <dt class="text-xs font-o-mono uppercase tracking-[0.16em] text-o-muted">
                      Email
                    </dt>
                    <dd class="mt-1 flex items-center gap-3">
                      <a
                        id="lineEmail"
                        href={"mailto:" <> email}
                        class="font-o-display font-bold text-xl select-all break-all"
                      >{email}</a>
                      <button
                        type="button"
                        id="copy-email"
                        phx-hook=".CopyText"
                        data-copy="lineEmail"
                        class="text-sm font-semibold text-o-accent"
                      >Copy</button>
                    </dd>
                  </div>
                  <div :if={phone}>
                    <dt class="text-xs font-o-mono uppercase tracking-[0.16em] text-o-muted">Text</dt>
                    <dd class="mt-1 flex items-center gap-3">
                      <a
                        id="linePhone"
                        href={"tel:" <> tel(phone)}
                        class="font-o-display font-bold text-xl select-all"
                        style="font-variant-numeric: tabular-nums"
                      >{phone}</a>
                      <button
                        type="button"
                        id="copy-phone"
                        phx-hook=".CopyText"
                        data-copy="linePhone"
                        class="text-sm font-semibold text-o-accent"
                      >Copy</button>
                    </dd>
                  </div>
                </dl>
              </.async_result>
            </div>
          </section>

          <!-- Right: form -->
          <section
            class="min-w-0 rounded-3xl bg-o-surface border border-o-line p-6 sm:p-10"
            style="box-shadow: 0 30px 60px -40px var(--shadow)"
          >
            <.form
              :if={!@sent}
              for={@form}
              id="contact-form"
              phx-submit="send"
              class="grid gap-7"
              novalidate
            >
              <div>
                <div id="whoLabel" class="text-sm font-semibold">I'm a</div>
                <div
                  role="radiogroup"
                  aria-labelledby="whoLabel"
                  id="roles"
                  class="flex flex-wrap gap-2 mt-3"
                >
                  <button
                    :for={r <- @roles}
                    type="button"
                    role="radio"
                    aria-checked={to_string(r == @role)}
                    phx-click="pick_role"
                    phx-value-role={r}
                    class="pill rounded-full border border-o-line px-4 py-2 text-sm font-medium transition-colors"
                  >{r}</button>
                </div>
              </div>
              <div>
                <label for="fName" class="text-sm font-semibold">Name</label>
                <input
                  id="fName"
                  name={@form[:name].name}
                  value={@form[:name].value}
                  class="field"
                  autocomplete="name"
                  maxlength="100"
                  placeholder="Your name"
                />
              </div>
              <div>
                <label for="fReach" class="text-sm font-semibold">Email or phone</label>
                <input
                  id="fReach"
                  name={@form[:reach].name}
                  value={@form[:reach].value}
                  class="field"
                  autocomplete="email"
                  maxlength="200"
                  placeholder="So we can write back"
                />
              </div>
              <div>
                <label for="fMsg" class="text-sm font-semibold">Message</label>
                <textarea
                  id="fMsg"
                  name={@form[:message].name}
                  rows="4"
                  maxlength="800"
                  class="field resize-none"
                  placeholder="How can we help?"
                >{@form[:message].value}</textarea>
              </div>
              <%!-- Honeypot: hidden from people, bots fill it in. --%>
              <div class="hidden" aria-hidden="true">
                <label for="fWebsite">Website</label>
                <input
                  id="fWebsite"
                  name={@form[:website].name}
                  value={@form[:website].value}
                  tabindex="-1"
                  autocomplete="off"
                />
              </div>
              <p :if={@error} id="formErr" class="text-sm text-o-hot -mt-3">{@error}</p>
              <button
                type="submit"
                phx-disable-with="Sending…"
                class="justify-self-start rounded-full bg-o-accent text-o-accentfg font-semibold px-7 py-3.5 inline-flex items-center gap-2"
              >
                Send message
                <svg
                  width="18"
                  height="18"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  stroke-width="2.2"
                  stroke-linecap="round"
                  stroke-linejoin="round"
                ><path d="M5 12h14M13 6l6 6-6 6" /></svg>
              </button>
            </.form>
            <div :if={@sent} id="sent" class="rise py-10">
              <span class="w-12 h-12 rounded-full bg-o-accent text-o-accentfg grid place-items-center"><svg
                width="24"
                height="24"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2.6"
                stroke-linecap="round"
              ><path d="m5 12 4.5 4.5L19 7" /></svg></span>
              <h2 class="font-o-display font-bold text-3xl mt-5">Thanks, {@sent.first_name}.</h2>
              <p class="text-o-muted mt-2">
                We'll reply to <span class="text-o-ink font-semibold">{@sent.reach}</span> soon.
              </p>
              <button type="button" phx-click="again" class="mt-6 text-sm font-semibold text-o-accent">Send another message</button>
            </div>
          </section>
        </main>

        <footer class="max-w-5xl mx-auto py-8 text-sm text-o-muted border-t border-o-line flex flex-wrap justify-between gap-3">
          <span>Fair delivery for DC restaurants and drivers</span>
          <span>Washington, DC</span>
        </footer>
      </div>

      <%!-- "Talk to Jay" call-back button, from testPages/contact-2.html. Runs in the .Callback hook;
           "ignore" keeps the countdown when the contact form re-renders. --%>
      <div id="callback" phx-hook=".Callback" phx-update="ignore">
        <button
          type="button"
          id="cb-launch"
          aria-haspopup="dialog"
          aria-expanded="false"
          aria-controls="cb-panel"
        >
          <span class="dot"></span><span id="cb-label">Talk to Jay</span>
        </button>

        <div id="cb-panel" role="dialog" aria-label="Request a call from Jay" hidden>
          <div class="cb-head">
            <div class="cb-av" aria-hidden="true">J</div>
            <div><b>Jay, founder</b><small>Usually calls within minutes</small></div>
            <button type="button" class="cb-x" id="cb-close" aria-label="Close">&times;</button>
          </div>

          <form id="cb-form" class="cb-body" novalidate>
            <div>
              <label for="cb-name">Your name</label>
              <input
                id="cb-name"
                class="cb-in"
                autocomplete="name"
                maxlength="100"
                placeholder="Full name"
              />
            </div>
            <div>
              <label for="cb-phone">Phone number</label>
              <input
                id="cb-phone"
                class="cb-in"
                type="tel"
                inputmode="tel"
                autocomplete="tel"
                placeholder="(202) 555-0147"
              />
            </div>
            <p id="cb-err" class="cb-err" role="alert" hidden></p>
            <button type="submit" class="cb-btn">Call me</button>
            <p class="cb-muted cb-center" style="margin:0">Jay will call you back at this number.</p>
          </form>

          <div id="cb-wait" class="cb-body cb-center" hidden>
            <p class="cb-muted">
              Thanks, <b id="cb-who" style="color:var(--ink)"></b>. Jay will be calling you in
            </p>
            <div class="cb-ring">
              <svg width="150" height="150" viewBox="0 0 150 150" aria-hidden="true">
                <circle cx="75" cy="75" r="66" fill="none" stroke="var(--line)" stroke-width="8" />
                <circle
                  id="cb-arc"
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
              <div class="t" id="cb-time" role="timer" aria-live="off">3:00</div>
            </div>
            <p id="cb-msg" class="cb-muted">Keep your phone nearby.</p>
            <button type="button" class="cb-link" id="cb-reset">Use a different number</button>
          </div>
        </div>
      </div>
    </div>

    <style>
      #cb-launch { position: fixed; right: max(16px, env(safe-area-inset-right, 0px)); bottom: max(16px, env(safe-area-inset-bottom, 0px)); z-index: 50;
        display: inline-flex; align-items: center; gap: .6rem; padding: .85rem 1.25rem; border-radius: 999px; border: 0; cursor: pointer;
        background: var(--accent); color: var(--accent-fg); font: 600 15px Figtree, system-ui, sans-serif;
        box-shadow: 0 14px 30px -10px var(--shadow, rgba(0,0,0,.35)); transition: transform .2s; }
      #cb-launch:hover { transform: translateY(-2px); }
      #cb-launch .dot { width: 9px; height: 9px; border-radius: 50%; background: var(--accent-fg); animation: cbpulse 1.6s ease-in-out infinite; }
      @keyframes cbpulse { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
      #cb-panel { position: fixed; right: max(16px, env(safe-area-inset-right, 0px)); bottom: calc(max(16px, env(safe-area-inset-bottom, 0px)) + 62px); z-index: 50;
        width: min(360px, calc(100vw - 32px)); background: var(--surface); color: var(--ink); border: 1px solid var(--line); border-radius: 24px;
        box-shadow: 0 30px 60px -25px var(--shadow, rgba(0,0,0,.4)); overflow: hidden; font-family: Figtree, system-ui, sans-serif;
        transform-origin: bottom right; animation: cbrise .25s cubic-bezier(.2,.8,.2,1); }
      #cb-panel[hidden], #cb-panel [hidden] { display: none; }
      @keyframes cbrise { from { transform: translateY(10px) scale(.97); opacity: 0 } to { transform: none; opacity: 1 } }
      @media (prefers-reduced-motion: reduce) { #cb-panel, #cb-launch .dot { animation: none; } }
      #cb-panel .cb-head { display: flex; align-items: center; gap: .75rem; padding: 1rem 1.25rem; background: var(--tint); border-bottom: 1px solid var(--line); }
      #cb-panel .cb-av { width: 38px; height: 38px; border-radius: 50%; background: var(--accent); color: var(--accent-fg); display: grid; place-items: center; font: 800 16px "Bricolage Grotesque", sans-serif; }
      #cb-panel .cb-head b { display: block; font: 700 16px "Bricolage Grotesque", sans-serif; }
      #cb-panel .cb-head small { color: var(--muted); font-size: 13px; }
      #cb-panel .cb-x { margin-left: auto; background: none; border: 0; color: var(--muted); font-size: 22px; line-height: 1; cursor: pointer; padding: 4px 8px; }
      #cb-panel .cb-body { padding: 1.25rem; display: grid; gap: 1rem; }
      #cb-panel .cb-body label { font-size: 13px; font-weight: 600; }
      #cb-panel .cb-in { width: 100%; box-sizing: border-box; margin-top: .25rem; border: 0; border-bottom: 1.5px solid var(--line); background: transparent; color: var(--ink); padding: .6rem 0; font: 16px Figtree, system-ui, sans-serif; border-radius: 0; box-shadow: none; }
      #cb-panel .cb-in:focus { outline: none; border-bottom-color: var(--accent); }
      #cb-panel .cb-btn { border: 0; cursor: pointer; border-radius: 999px; padding: .85rem 1.25rem; background: var(--accent); color: var(--accent-fg); font: 600 15px Figtree, system-ui, sans-serif; }
      #cb-panel .cb-btn:disabled { opacity: .6; cursor: default; }
      #cb-panel .cb-err { color: var(--hot); font-size: 13px; margin: 0; }
      #cb-panel .cb-ring { position: relative; width: 150px; height: 150px; margin: .25rem auto; }
      #cb-panel .cb-ring svg { transform: rotate(-90deg); }
      #cb-panel .cb-ring .t { position: absolute; inset: 0; display: grid; place-items: center; font: 800 34px "JetBrains Mono", ui-monospace, monospace; font-variant-numeric: tabular-nums; }
      #cb-panel .cb-center { text-align: center; }
      #cb-panel .cb-center p { margin: 0; }
      #cb-panel .cb-muted { color: var(--muted); font-size: 14px; }
      #cb-panel .cb-link { background: none; border: 0; color: var(--accent); font: 600 13px Figtree, system-ui, sans-serif; cursor: pointer; }
      #cb-launch:focus-visible, #cb-panel :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
    </style>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".Callback">
      export default {
        mounted() {
          const WAIT_MS = 3 * 60 * 1000, KEY = 'callback_request';
          const $ = id => this.el.querySelector('#' + id);
          const panel = $('cb-panel'), launch = $('cb-launch'), label = $('cb-label'), form = $('cb-form'), wait = $('cb-wait'), btn = form.querySelector('.cb-btn');
          let state = null;

          // The countdown survives a page reload (this browser only).
          const load = () => { try { return JSON.parse(localStorage.getItem(KEY)); } catch { return null; } };
          const save = s => { try { s ? localStorage.setItem(KEY, JSON.stringify({ name: s.name, endAt: s.endAt })) : localStorage.removeItem(KEY); } catch {} };
          const fmt = ms => { const s = Math.floor(Math.abs(ms) / 1000); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };

          const open = o => { panel.hidden = !o; launch.setAttribute('aria-expanded', o); if (o) (state ? $('cb-reset') : $('cb-name')).focus(); };
          launch.onclick = () => open(panel.hidden);
          $('cb-close').onclick = () => { open(false); launch.focus(); };
          this.onKey = e => { if (e.key === 'Escape' && !panel.hidden) { open(false); launch.focus(); } };
          document.addEventListener('keydown', this.onKey);

          $('cb-phone').addEventListener('input', e => {
            const d = e.target.value.replace(/\D/g, '').replace(/^1(?=\d{10})/, '').slice(0, 10);
            e.target.value = d.length > 6 ? `(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}` : d.length > 3 ? `(${d.slice(0,3)}) ${d.slice(3)}` : d;
          });

          const showErr = msg => { const err = $('cb-err'); err.textContent = msg; err.hidden = !msg; };

          form.addEventListener('submit', e => {
            e.preventDefault();
            const name = $('cb-name').value.trim(), phone = $('cb-phone').value.trim();
            const problem = !name ? 'Please add your name.' : phone.replace(/\D/g, '').length < 10 ? 'Please enter a 10-digit phone number.' : '';
            if (problem) return showErr(problem);
            showErr('');
            btn.disabled = true; btn.textContent = 'Sending…';
            // The server emails Jay. Start the countdown only once that worked.
            this.pushEvent('callback', { name, phone }, reply => {
              btn.disabled = false; btn.textContent = 'Call me';
              if (!reply || !reply.ok) return showErr((reply && reply.error) || 'Couldn\'t send right now.');
              state = { name, endAt: Date.now() + WAIT_MS };
              save(state);
              show();
            });
          });

          const render = () => {
            const left = state.endAt - Date.now(), arc = $('cb-arc'), t = $('cb-time'), msg = $('cb-msg');
            if (left > 0) {
              t.textContent = fmt(left);
              arc.style.strokeDashoffset = 414.7 * (1 - left / WAIT_MS);
              msg.textContent = 'Keep your phone nearby.';
            } else {
              // Timer keeps going past zero, counting how long it has been.
              t.textContent = '+' + fmt(left);
              arc.style.strokeDashoffset = 0;
              msg.textContent = left > -60000 ? 'Jay is dialing you now. Pick up!' : 'Still on it. Jay will reach you very shortly.';
            }
          };

          const show = () => {
            form.hidden = true; wait.hidden = false;
            $('cb-who').textContent = state.name.split(' ')[0];
            clearInterval(this.tick); render(); this.tick = setInterval(render, 250);
            label.textContent = 'Jay is calling soon';
          };

          $('cb-reset').onclick = () => {
            clearInterval(this.tick); state = null; save(null); form.reset(); wait.hidden = true; form.hidden = false;
            label.textContent = 'Talk to Jay'; $('cb-name').focus();
          };

          state = load();
          if (state && state.endAt) show();
        },
        destroyed() { clearInterval(this.tick); document.removeEventListener('keydown', this.onKey); }
      }
    </script>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyText">
      export default {
        mounted() {
          this.el.addEventListener('click', () => {
            const b = this.el, el = document.getElementById(b.dataset.copy);
            if (!el) return;
            const selectIt = () => { const r = document.createRange(); r.selectNodeContents(el); const s = getSelection(); s.removeAllRanges(); s.addRange(r); };
            try { navigator.clipboard.writeText(el.textContent).then(() => { b.textContent = 'Copied'; setTimeout(() => b.textContent = 'Copy', 1500); }, selectIt); } catch { selectIt(); }
          });
        }
      }
    </script>
    """
  end

  defp tel(phone), do: String.replace(phone, ~r/[^\d+]/, "")
end
