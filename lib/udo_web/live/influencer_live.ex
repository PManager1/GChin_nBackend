defmodule UdoWeb.InfluencerLive do
  use UdoWeb, :live_view

  # /influencer: where a food creator lands from Jay's email. Video, the offer, and an apply
  # form (Udo.Leads.creator_apply/1: saved as a lead, emailed to the admin).
  # Invite-only: `noindex: true` puts a robots noindex meta in the root layout. Delete it to
  # make the page public.
  # Filled in on /a/sitesettings → Content, no deploy needed:
  #   * influencer_vimeo_id: "123456789" or "123456789/abc123" (private link hash). Until it's
  #     set, a same-size "Video coming soon" card shows.
  #   * influencer_cap: the most a creator can earn, like "$500". Until it's set, the earn card
  #     leaves out the "until you've earned" part.
  # Everything is in the first HTML (no hook), so nothing pops in when the socket connects.
  # Same look as /owner: "o-" Tailwind colors (see app.css) and the same token block.

  alias Udo.{Leads, SiteVariables}

  @blank %{"name" => "", "email" => "", "handles" => "", "city" => "", "knows_owners" => "", "website" => ""}

  # ID, then an optional private hash ("/abc123" or "?h=abc123"); a vimeo.com link works too.
  @vimeo_re ~r"^(?:https?://(?:www\.|player\.)?vimeo\.com/(?:video/)?)?(\d{4,15})(?:(?:/|\?h=)([0-9a-zA-Z]{4,30}))?(?:[?&#].*)?$"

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
       noindex: true,
       page_title: "For creators",
       company: SiteVariables.company_name(),
       vimeo: vimeo_src(SiteVariables.content("influencer_vimeo_id")),
       cap: blank_to_nil(SiteVariables.content("influencer_cap")),
       contact_email: blank_to_nil(SiteVariables.get()["contact_email"]),
       ip: UdoWeb.ContactLive.visitor_ip(socket),
       form: to_form(@blank, as: :creator),
       error: nil,
       saved: false
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def handle_event("apply", %{"creator" => params}, socket) when is_map(params) do
    attrs = %{
      name: params["name"],
      email: params["email"],
      handles: params["handles"],
      city: params["city"],
      knows_owners: params["knows_owners"],
      website: params["website"],
      ip: socket.assigns.ip
    }

    error =
      case Leads.creator_apply(attrs) do
        {:ok, _lead_or_ignored} -> nil
        {:error, :invalid, message} -> message
        {:error, :limited} -> "Too many tries. Please wait a few minutes."
        {:error, _} -> "Something went wrong. Please try again."
      end

    if error,
      do: {:noreply, assign(socket, error: error, form: to_form(Map.merge(@blank, params), as: :creator))},
      else: {:noreply, assign(socket, saved: true, error: nil)}
  end

  @doc """
  The Vimeo player URL for what was typed on /a/sitesettings, or nil. Takes "123456789",
  "123456789/abc123", "123456789?h=abc123" or a vimeo.com link. Only digits and the letters
  of a private link hash get into the URL. Captions on (`texttrack=en`); Vimeo's view stats
  stay on (no `dnt`).
  """
  def vimeo_src(value) do
    value = value |> to_string() |> String.trim()

    case Regex.run(@vimeo_re, value) do
      [_, id, hash] -> "https://player.vimeo.com/video/#{id}?h=#{hash}&texttrack=en"
      [_, id] -> "https://player.vimeo.com/video/#{id}?texttrack=en"
      nil -> nil
    end
  end

  defp blank_to_nil(value) do
    value = value |> to_string() |> String.trim()
    if value == "", do: nil, else: value
  end

  @impl true
  def render(assigns) do
    ~H"""
    <style>
      #influencer-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6;
      }
      [data-theme="dark"] #influencer-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328; color-scheme: dark;
      }
      #influencer-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #influencer-page h1, #influencer-page h2, #influencer-page h3 { text-wrap: balance; }
      #influencer-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      #influencer-page details > summary { list-style: none; }
      #influencer-page details > summary::-webkit-details-marker { display: none; }
      #influencer-page details[open] .plus { transform: rotate(45deg); }
      #influencer-page .plus { transition: transform .2s; }
      #influencer-page .hp { position: absolute; left: -10000px; width: 1px; height: 1px; overflow: hidden; }
      @media (prefers-reduced-motion: reduce) { #influencer-page .plus { transition: none; } }
    </style>

    <div id="influencer-page">
      <div class="px-4 sm:px-6">
        <!-- Nav -->
        <header class="max-w-6xl mx-auto flex items-center justify-between py-5">
          <.link navigate={~p"/"} class="font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
          <a href="#apply" class="rounded-full bg-o-accent text-o-accentfg px-5 py-2.5 text-sm font-semibold shadow-sm">Apply</a>
        </header>

        <main class="max-w-6xl mx-auto">
          <!-- Intro -->
          <section class="pt-6 pb-12 text-center">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-4">For food creators and partners</p>
            <h1 class="font-o-display font-extrabold text-[2.4rem] sm:text-6xl leading-[1.04] tracking-tight max-w-4xl mx-auto">Help restaurants keep what they earn. <span class="text-o-accentink">Get paid when they switch.</span></h1>
            <p class="mt-6 text-lg text-o-muted max-w-2xl mx-auto">{@company} charges restaurants <strong class="text-o-ink">0% commission</strong>. Bring restaurants and earn <strong class="text-o-ink">75¢ of every $1</strong> we collect on their orders.</p>
          </section>

          <!-- Video: fixed 16:9 box, so nothing jumps when the player loads -->
          <section id="video" class="pb-16">
            <div class="max-w-[900px] mx-auto">
              <div class="aspect-video w-full overflow-hidden rounded-3xl border border-o-line bg-o-surface shadow-[0_24px_50px_-28px_rgba(0,0,0,.45)]">
                <iframe
                  :if={@vimeo}
                  id="video-player"
                  src={@vimeo}
                  loading="lazy"
                  class="h-full w-full"
                  allow="fullscreen; picture-in-picture"
                  allowfullscreen
                  title={"A note from Jay, founder of #{@company}"}
                ></iframe>
                <div :if={!@vimeo} id="video-soon" class="flex h-full w-full flex-col items-center justify-center gap-3 bg-gradient-to-br from-o-surface to-o-tint text-center p-6">
                  <svg class="h-12 w-12 text-o-accentink" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5.5v13l10.5-6.5z" /></svg>
                  <p class="font-o-display font-bold text-2xl">Video coming soon</p>
                </div>
              </div>
              <p class="mt-4 text-center text-sm text-o-muted">A 3-minute note from Jay, founder.</p>
              <div class="mt-6 grid gap-2 text-o-muted max-w-2xl mx-auto text-center">
                <p>The big delivery apps take up to 30% of every order from independent restaurants.</p>
                <p>{@company} takes 0% commission. Customers pay a flat $1 per order instead.</p>
                <p>Restaurants trust the people they already follow. That's you.</p>
                <p>Introduce the owners you know, and you share in what we earn from them.</p>
              </div>
            </div>
          </section>

          <!-- The offer -->
          <section id="offer" class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">The offer</p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">Simple. You bring restaurants, you share what we earn.</h2>
            <div class="mt-8 grid sm:grid-cols-3 gap-4">
              <div class="rounded-2xl border border-o-line bg-o-surface p-6">
                <div class="font-o-mono text-xs text-o-muted">What you do</div>
                <p class="font-o-display font-bold text-2xl mt-3 leading-snug">Share {@company} and introduce restaurant owners you know.</p>
              </div>
              <div id="offer-earn" class="rounded-2xl bg-o-accent text-o-accentfg p-6">
                <div class="font-o-mono text-xs opacity-80">What you earn</div>
                <div class="font-o-display font-bold text-5xl mt-3">75¢</div>
                <p class="text-sm opacity-90 mt-2">of every $1 we collect on each restaurant you bring<%= if @cap do %>, until you've earned {@cap}<% end %>.</p>
              </div>
              <div class="rounded-2xl border border-o-line bg-o-surface p-6">
                <div class="font-o-mono text-xs text-o-muted">How you get paid</div>
                <p class="font-o-display font-bold text-2xl mt-3 leading-snug">We share the details when you're approved.</p>
              </div>
            </div>
          </section>

          <!-- How it works -->
          <section id="how" class="py-14 border-t border-o-line">
            <div class="grid lg:grid-cols-[1fr_1.3fr] gap-10">
              <div>
                <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">How it works</p>
                <h2 class="font-o-display font-bold text-3xl tracking-tight leading-tight">Four steps.</h2>
              </div>
              <ol class="grid gap-3">
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">01</span><div><div class="font-semibold">Apply</div><div class="text-sm text-o-muted">Takes a minute. The form is below.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">02</span><div><div class="font-semibold">Jay reaches out</div><div class="text-sm text-o-muted">By email, to talk it through.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">03</span><div><div class="font-semibold">Introduce restaurants</div><div class="text-sm text-o-muted">Share {@company} with owners you know.</div></div></li>
                <li class="flex gap-4 rounded-2xl border border-o-line bg-o-surface p-4"><span class="font-o-mono text-sm text-o-accentink">04</span><div><div class="font-semibold">Get paid</div><div class="text-sm text-o-muted">As their orders come in.</div></div></li>
              </ol>
            </div>
          </section>

          <!-- What owners lose -->
          <section class="py-14 border-t border-o-line">
            <div class="rounded-2xl bg-o-tint p-6 sm:p-8 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-5">
              <p class="font-o-display font-bold text-2xl sm:text-3xl tracking-tight max-w-2xl">On a $30 order, the big apps take about $9. <span class="text-o-accentink">We take $0 commission.</span></p>
              <a href="/owner#calc" class="shrink-0 self-start sm:self-auto rounded-full bg-o-ink text-o-bg px-5 py-3 font-semibold">Show owners the math</a>
            </div>
          </section>

          <!-- FAQ: same accordion as the home page -->
          <section id="faq" class="py-14 border-t border-o-line">
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">FAQ</h2>
            <div class="mt-4 divide-y divide-o-line border-b border-o-line max-w-4xl">
              <%!-- Jay: replace with how and when creators are paid before emailing anyone. --%>
              <details class="py-6" open><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">How do I get paid, and when?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">We share the payment details with you when you're approved. You earn as the restaurants you bring get orders.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Do I need a big following?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">No. Knowing restaurant owners, and having them trust you, matters more than follower count.</p></details>
              <%!-- Jay: check this wording with your accountant. --%>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Am I an employee?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">No. You're an independent partner, not an employee of {@company}.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">What do I have to disclose when I post?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">That {@company} pays you. Say it clearly in every post about us, for example with #ad or "paid partner".</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">Is {@company} live in my city?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">We're starting in Washington, DC. Restaurants anywhere in the US can join, and we open an area as restaurants there sign up.</p></details>
              <details class="py-6"><summary class="flex justify-between items-center gap-6 text-xl sm:text-2xl font-medium">How do you know a restaurant came from me?<span class="plus text-3xl text-o-accentink leading-none">+</span></summary><p class="text-lg leading-[1.8] text-o-muted mt-4">We'll set that up with you when you're approved.</p></details>
            </div>
          </section>

          <!-- Apply -->
          <section id="apply" class="py-14 border-t border-o-line">
            <div class="max-w-2xl mx-auto rounded-2xl bg-o-surface border border-o-line overflow-hidden">
              <div class="bg-o-tint px-5 sm:px-6 py-3 text-sm font-semibold">Apply</div>
              <div class="p-5 sm:p-6">
                <.form :if={!@saved} for={@form} id="apply-form" phx-submit="apply" class="grid gap-3">
                  <h2 class="font-o-display font-bold text-2xl">Ask to talk with Jay</h2>
                  <p class="text-o-muted text-sm -mt-1">This is only a request to talk. Nothing to sign yet.</p>
                  <div><label for="creator-name" class="text-sm font-semibold">Your name</label>
                    <input id="creator-name" name={@form[:name].name} value={@form[:name].value} required maxlength="60" autocomplete="name" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" /></div>
                  <div><label for="creator-email" class="text-sm font-semibold">Email</label>
                    <input id="creator-email" name={@form[:email].name} value={@form[:email].value} type="email" required maxlength="160" autocomplete="email" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" /></div>
                  <div><label for="creator-handles" class="text-sm font-semibold">Instagram / TikTok handle(s)</label>
                    <input id="creator-handles" name={@form[:handles].name} value={@form[:handles].value} required maxlength="120" placeholder="@yourname" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" /></div>
                  <div><label for="creator-city" class="text-sm font-semibold">City</label>
                    <input id="creator-city" name={@form[:city].name} value={@form[:city].value} required maxlength="80" autocomplete="address-level2" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" /></div>
                  <div><label for="creator-owners" class="text-sm font-semibold">Do you know restaurant owners? <span class="font-normal text-o-muted">(optional)</span></label>
                    <textarea id="creator-owners" name={@form[:knows_owners].name} rows="3" maxlength="1000" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5">{@form[:knows_owners].value}</textarea></div>
                  <%!-- Honeypot: people never see or reach this box; bots fill it in (Leads.creator_apply/1). --%>
                  <div class="hp" aria-hidden="true">
                    <label for="creator-website">Website</label>
                    <input id="creator-website" name={@form[:website].name} value={@form[:website].value} tabindex="-1" autocomplete="off" />
                  </div>
                  <p :if={@error} id="apply-error" class="text-sm text-o-hot">{@error}</p>
                  <button class="mt-2 rounded-full bg-o-accent text-o-accentfg font-semibold py-3">Send</button>
                </.form>

                <div :if={@saved} id="apply-thanks" class="py-6 text-center">
                  <p class="font-o-display font-bold text-2xl">Thanks, Jay will email you.</p>
                </div>
              </div>
            </div>
          </section>

          <!-- Founder note -->
          <section class="py-14 border-t border-o-line">
            <div class="max-w-2xl">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">From the founder</p>
              <p class="font-o-display text-2xl sm:text-3xl leading-snug font-medium">I'm Jay, an engineer who served in the US military.</p>
              <p class="font-o-display text-2xl sm:text-3xl leading-snug font-medium mt-2">I'm building {@company} with a small team.</p>
              <p :if={@contact_email} class="mt-5 text-o-muted">Email me: <a href={"mailto:" <> @contact_email} class="text-o-accentink underline underline-offset-4">{@contact_email}</a></p>
            </div>
          </section>

          <p id="earnings-note" class="pb-10 text-xs text-o-muted">Earnings depend on the orders restaurants actually do. Nothing is guaranteed.</p>
        </main>
      </div>
    </div>
    """
  end
end
