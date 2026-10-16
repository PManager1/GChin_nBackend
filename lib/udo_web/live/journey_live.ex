defmodule UdoWeb.JourneyLive do
  use UdoWeb, :live_view

  # /journey — Jay's story page, design copied from testPages/the-journey.html (same way as ContactLive).
  # The company name comes from Udo.SiteVariables (set on /a/sitesettings).
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #journey-page.

  # ============ EDIT HERE ============
  # @video_src: URL of the 60 sec selfie video. @video_poster: a still photo of Jay (optional).
  # @story: one map per chapter, shown in this order. "%{company}" becomes the company name.
  # video = short clip (10-20 sec), caption = words on the clip (defaults to title),
  # photo = image used when there is no clip.
  @video_src ""
  @video_poster ""
  @story [
     %{
      date: "2020",
      tag: "California , Silicon Valley",
      title: "Building Addiction to code",
      text:
        "In the 2010s I have worked on severla projects at varoius companies like Apple, Walmart Labs (ecommmerce platform not the grocery aisle, people do confuse me with that. haha ) 

        "
    },
    %{
      date: "2020",
      tag: "Move to Miami, Florida ",
      title: "First time outside of Silicon Valley",
      text:
        "They say REal estate is where its it.  I moved there not knowing what the process is going to be , <br/> 
        I thought it woudl be like somebody will send me to the client and i will collect the payment , not knowing that , Its mostly cold calling, & pre-sale work and very little collectign the payment. 
        <br/>
        I had to work from the website CRM,  so i build  my own mobile app which was a big thing at then. 
        <br/>
        The guy does mutliple deals a day offered me to partner up with him, I dont have busienss mind and built the thing for other people to use it, only to find out later he chnaged his mind. 
        <br/>
        Hindsight I learned i wasn't a good businessman. 
        
        "
    },
    
    %{
      date: "2020",
      tag: "Business Acquisitions -  CA -> Ohio",
      title: "Talking to business owners to sell their business to me /us",
      text:
        "Kept doing programing jobs.  Then started looking into busienss acquisitons.
        <br/><br/>
        The doc wants a million more in addition to the Ebidta multiple because he spent so much money on building/ renovating his office.
          <br/><br/>
        A dog boarding business owner wants to sell me the business but she owes more to the SBA's PPP loan  & she used the loan for  construction, business is cashflow positive but I cant own it but first i'll have to pay to the loan but the loan amount is more than the value of the business.

        "
    },
    %{
      date: "2022",
      tag: "Moved to DC/Maryland",
      title: "Where it all started",
      text:
        "Write the moment you first got the idea or took the first leap. Keep it short and personal."
    },
    %{
      date: "2021",
      tag: "The start",
      title: "Where it all started",
      text:
        "Write the moment you first got the idea or took the first leap. Keep it short and personal."
    },
    %{
      date: "Spring 2024",
      tag: "On the road",
      title: "Driving Uber",
      text:
        "0-99---Long shifts, short margins. <br/> This is where I first saw how little the person behind the wheel keeps.


        We come to this life and a vast majority of our lives is spent running after chasing to meet live's basic financial needs.
        It should not be like that.

        <br/> I learned that so many other people are also ADHD.

        <br/> At one point I even thought of selling food to students the DC area, atleast i'll be able to make decent money than what the rideshare companies pay. 

        "
    },

    %{
      date: "Spring 2025",
      tag: "On the road",
      title: "Driving Uber - 2",
      text:
        "I had no experience in customer service, I'd ask all riders what do you think of a this app / company name , 
        with time i learned first get teh vibe if the person is willing to talk to you. LOL. 
        
        <br/>. I learned there are few jobs types that can make you $500 to $800 net a day. 
        <br/>
        For women its hair / beauty related enterprenuership and for men go into the trade jobs. 

        "
    },


    %{
      date: "Spring 2025",
      tag: "People are special",
      title: "AI",
      text:
        "This AI thing is taking jobs from so many people. I deeply worry about it, more than many others , maybe bc of my astrology planetary combination. 
        <br/>
        

        "
    },

    %{
      date: "Summer 2021",
      tag: "Listening",
      title: "Talking with everyone",
      text:
        "Riders, drivers, shop owners. I asked questions and wrote down every complaint I heard."
    },
    %{
      date: "2022",
      tag: "New city",
      title: "Moving to Washington, DC",
      text: "A fresh start in a city full of independent restaurants and hungry people."
    },
    %{
      date: "2022",
      tag: "On the road",
      title: "Delivering for DoorDash",
      text:
        "Standing at counters waiting on orders, I watched restaurants lose up to 30% on every ticket."
    },
    %{
      date: "2023",
      tag: "The problem",
      title: "Doing the math",
      text:
        "Put the fees side by side with a restaurant's margins. It did not add up. Add your numbers here."
    },
    %{
      date: "2023",
      tag: "Building",
      title: "Coding at night ",
      text: "Nights and weekends, one tutorial at a time, until I could build the thing myself."
    },
     %{
      date: "2023",
      tag: "Naming",
      title: "Finding the name is hard ",
      text: "Nights and weekends, one tutorial at a time, until I could build the thing myself."
    },
    %{
      date: "2024",
      tag: "Building",
      title: "The first version of %{company}",
      text:
        "--- open books on every transaction, and drivers keeping 100% of tips."
    },
    %{
      date: "2024",
      tag: "Community",
      title: "Knocking on restaurant doors",
      text: "First conversations with owners across DC. Add a story or a quote from one of them."
    },
    %{
      date: "Today",
      tag: "Now",
      title: "Founding seats are open",
      text:
        "The first 15 restaurants per neighborhood lock in 50¢ per order for life. Come build this with me."
    }
  ]

  # ===================================

  on_mount {UdoWeb.UserAuth, :mount_current_user}

  @impl true
  def mount(_params, _session, socket) do
    company = Udo.SiteVariables.company_name()

    story =
      for e <- @story do
        e = Map.merge(%{video: "", caption: "", photo: ""}, e)
        %{e | title: String.replace(e.title, "%{company}", company)}
      end

    {:ok,
     assign(socket,
       page_title: "Our story",
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: true,
       company: company,
       story: story,
       video_src: @video_src,
       video_poster: @video_poster
     ), layout: {UdoWeb.Layouts, :app}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link
      rel="stylesheet"
      href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600&family=JetBrains+Mono:wght@400;600&display=swap"
    />
    <style>
      #journey-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --hot: #D9482B; --paper: #FBFAF4; --tint: #E3EEE6;
      }
      [data-theme="dark"] #journey-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --hot: #FF7A5C; --paper: #1D2821; --tint: #1F3328; color-scheme: dark;
      }
      #journey-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #journey-page h1, #journey-page h2, #journey-page h3 { text-wrap: balance; }
      #journey-page .rail { position: absolute; left: 19px; top: 0; bottom: 0; width: 2px; background: repeating-linear-gradient(var(--line) 0 6px, transparent 6px 12px); }
      #journey-page .reveal { opacity: 0; transform: translateY(18px); transition: opacity .6s, transform .6s; }
      #journey-page .reveal.in { opacity: 1; transform: none; }
      @keyframes journey-ring { 0% { box-shadow: 0 0 0 0 color-mix(in srgb, var(--accent) 45%, transparent) } 100% { box-shadow: 0 0 0 22px transparent } }
      #journey-page .ring { animation: journey-ring 2s infinite; }
      @media (prefers-reduced-motion: reduce) { #journey-page .reveal { opacity: 1; transform: none; transition: none; } #journey-page .ring { animation: none; } }
      #journey-page .ph { background: repeating-linear-gradient(135deg, var(--tint) 0 12px, var(--paper) 12px 24px); }
      #journey-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      #journey-page dialog { border: 0; padding: 0; background: transparent; max-width: min(92vw, 520px); width: 100%; margin: auto; }
      #journey-page dialog::backdrop { background: rgba(0,0,0,.7); }
    </style>

    <div
      id="journey-page"
      phx-hook=".JourneyPage"
      phx-update="ignore"
      data-video-src={@video_src}
      data-video-poster={@video_poster}
    >
      <div class="px-4 sm:px-6">
        <header class="max-w-5xl mx-auto flex items-center justify-between py-5">
          <a href="#top" class="font-o-display font-extrabold text-2xl tracking-tight">{@company}</a>
          <nav class="flex items-center gap-5 text-sm">
            <a href="#story" class="hidden sm:inline text-o-muted hover:text-o-ink">The journey</a>
            <.link
              navigate={~p"/owner"}
              class="rounded-full bg-o-ink text-o-bg px-4 py-2 font-semibold"
            >Claim a seat</.link>
          </nav>
        </header>

        <main id="top" class="max-w-5xl mx-auto">
          <!-- Intro + video -->
          <section class="grid md:grid-cols-[1.3fr_1fr] gap-10 items-center pt-6 pb-16">
            <div class="min-w-0">
              <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-4">
                Our story
              </p>
              <h1 class="font-o-display font-extrabold text-[2.5rem] sm:text-6xl leading-[1.03] tracking-tight">
                From the driver's seat to <span class="text-o-accent">your side of the counter.</span>
              </h1>
              <p class="mt-6 text-lg text-o-muted max-w-xl">
                I drove. I delivered. I watched restaurants hand over 30% and drivers burn their own gas. So I started building {@company}: $1 an order, and drivers who actually get paid.
              </p>
              <a
                href="#story"
                class="mt-7 inline-block rounded-full bg-o-accent text-o-accentfg px-6 py-3 font-semibold"
              >Read the journey ↓</a>
            </div>
            <div class="justify-self-center text-center">
              <button
                id="playBtn"
                type="button"
                aria-label="Play video message from Jay"
                class="relative block w-56 h-56 sm:w-64 sm:h-64 rounded-full overflow-hidden border-4 border-o-accent ring group bg-o-tint"
              >
                <img
                  :if={@video_poster != ""}
                  src={@video_poster}
                  alt=""
                  class="absolute inset-0 w-full h-full object-cover"
                />
                <span :if={@video_poster == ""} class="absolute inset-0 ph"></span>
                <span class="absolute inset-0 grid place-items-center">
                  <span class="w-16 h-16 rounded-full bg-o-accent text-o-accentfg grid place-items-center shadow-lg group-hover:scale-110 transition">
                    <svg
                      width="26"
                      height="26"
                      viewBox="0 0 24 24"
                      fill="currentColor"
                      aria-hidden="true"
                    ><path d="M8 5v14l11-7z" /></svg>
                  </span>
                </span>
              </button>
              <p class="mt-5 font-o-display font-bold text-lg">Hear it from Jay</p>
              <p class="text-sm text-o-muted font-o-mono">Tap to play · 60 sec</p>
            </div>
          </section>

          <!-- Why watch -->
          <section class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
              Why there are videos
            </p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">
              Behind most delivery apps there's no face. Here's mine.
            </h2>
            <p class="mt-4 text-lg text-o-muted max-w-2xl">
            I think its super important for me to tell others who are they dealing with here,
            Bc they are going to use the service with their credit card. .
            </p>
            <div class="mt-8 grid md:grid-cols-3 gap-4">
              <div class="rounded-xl border border-o-line bg-o-surface p-5">
                <h3 class="font-semibold text-lg">If you own a restaurant</h3>
                <p class="text-sm text-o-muted mt-2">
                  Decide for yourself if I'm someone you'd hand your business to. I've stood at your counter, waiting on your food, and I know what those fees do to a thin margin.
                </p>
              </div>
              <div class="rounded-xl border border-o-line bg-o-surface p-5">
                <h3 class="font-semibold text-lg">If you order food</h3>
                <p class="text-sm text-o-muted mt-2">
                  When you order through {@company}, more of your money lands with the kitchen that made your meal and the driver who brought it, instead of a company you'll never meet. Watch, and know who you're supporting.
                </p>
              </div>
              <div class="rounded-xl border border-o-line bg-o-surface p-5">
                <h3 class="font-semibold text-lg">If you drive</h3>
                <p class="text-sm text-o-muted mt-2">
                  I drove too. See what I saw, and why drivers keep 100% of their tips here.
                </p>
              </div>
            </div>
            <p class="mt-6 font-o-display text-xl font-medium max-w-2xl">
              If I promise something here and break it later, you'll have it on video. That's the point.
            </p>
            <p class="mt-2 text-sm text-o-muted font-o-mono">
              Clips play quietly with captions · tap one for sound
            </p>
          </section>

          <!-- Timeline -->
          <section id="story" class="py-14 border-t border-o-line">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accent mb-3">
              The journey
            </p>
            <h2 class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight max-w-2xl">
              Few chapters. 
            </h2>
            <div class="relative mt-10">
              <div class="rail" aria-hidden="true"></div>
              <ol id="timeline" class="flex flex-col gap-10">
                <li :for={{e, i} <- Enum.with_index(@story)} class="reveal relative pl-14">
                  <span
                    class={[
                      "absolute left-0 top-1 w-10 h-10 rounded-full grid place-items-center font-o-mono text-sm font-semibold",
                      if(i == length(@story) - 1,
                        do: "bg-o-hot text-white",
                        else: "bg-o-accent text-o-accentfg"
                      )
                    ]}
                    style="box-shadow: 0 0 0 6px var(--bg)"
                  >{String.pad_leading(to_string(i + 1), 2, "0")}</span>
                  <article class="grid md:grid-cols-[1fr_240px] gap-4 rounded-2xl bg-o-surface border border-o-line p-4 sm:p-5">
                    <div class="min-w-0">
                      <div class="flex flex-wrap items-center gap-2 font-o-mono text-xs uppercase tracking-widest">
                        <span class="text-o-accent font-semibold">{e.date}</span>
                        <span
                          :if={e.tag != ""}
                          class="rounded-full bg-o-tint px-2 py-0.5 text-o-muted"
                        >{e.tag}</span>
                      </div>
                      <h3 class="font-o-display font-bold text-2xl mt-2 leading-tight">{e.title}</h3>
                      <p class="text-o-muted mt-2">{raw(e.text)}</p>
                    </div>
                    <.chapter_media e={e} i={i} />
                  </article>
                </li>
              </ol>
            </div>
          </section>

          <!-- CTA -->
          <section class="py-14 border-t border-o-line">
            <div class="rounded-2xl bg-o-ink text-o-bg p-8 sm:p-12 text-center">
              <h2 class="font-o-display font-extrabold text-3xl sm:text-5xl tracking-tight">
                Be one of the first 15.
              </h2>
              <p class="mt-3 opacity-80 max-w-lg mx-auto">
                $0 per order for 12 months, then 50¢ for life. Written in your contract.
              </p>
              <.link
                navigate={~p"/owner"}
                class="mt-6 inline-block rounded-full bg-o-accent text-o-accentfg px-7 py-3 font-semibold"
              >Check seats near you</.link>
            </div>
          </section>
        </main>

      </div>

      <dialog id="vid">
        <div class="rounded-2xl overflow-hidden bg-o-surface border border-o-line">
          <div class="flex justify-between items-center px-4 py-2 text-sm">
            <span class="font-semibold">A message from Jay</span>
            <button
              id="closeVid"
              type="button"
              class="px-2 py-1 rounded hover:bg-o-tint"
              aria-label="Close"
            >✕</button>
          </div>
          <video id="player" controls playsinline class="w-full bg-black max-h-[70vh]"></video>
          <p id="noVid" class="p-5 text-sm text-o-muted" hidden>No video yet. Check back soon.</p>
        </div>
      </dialog>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".JourneyPage">
      export default {
        mounted() {
          const root = this.el, $ = id => root.querySelector('#' + id);

          // scroll reveal
          const io = new IntersectionObserver(es => es.forEach(x => { if (x.isIntersecting) { x.target.classList.add('in'); io.unobserve(x.target); } }), { threshold: .12 });
          root.querySelectorAll('.reveal').forEach(el => io.observe(el));

          // chapter clips: play muted when visible, pause when not, tap for sound
          const clips = root.querySelectorAll('.clip');
          const cio = new IntersectionObserver(es => es.forEach(x => {
            const v = x.target; if (x.isIntersecting) { if (!v.src) v.src = v.dataset.src; v.play().catch(() => {}); } else v.pause();
          }), { threshold: .5 });
          clips.forEach(v => {
            cio.observe(v);
            const b = v.parentElement.querySelector('.snd');
            b.addEventListener('click', () => {
              clips.forEach(o => { if (o !== v) { o.muted = true; o.parentElement.querySelector('.snd').textContent = '🔇 Tap for sound'; } });
              v.muted = !v.muted; b.textContent = v.muted ? '🔇 Tap for sound' : '🔊 Sound on'; v.play().catch(() => {});
            });
          });

          // big video
          const dlg = $('vid'), player = $('player'), noVid = $('noVid'), src = root.dataset.videoSrc;
          $('playBtn').addEventListener('click', () => {
            dlg.showModal();
            if (src) { player.hidden = false; noVid.hidden = true; if (!player.src) player.src = src; player.play().catch(() => {}); }
            else { player.hidden = true; noVid.hidden = false; }
          });
          const closeV = () => { player.pause(); dlg.close(); };
          $('closeVid').addEventListener('click', closeV);
          dlg.addEventListener('click', e => { if (e.target === dlg) closeV(); });

          this.observers = [io, cio];
        },
        destroyed() { (this.observers || []).forEach(o => o.disconnect()); }
      }
    </script>
    """
  end

  # A chapter's clip, its photo, or a striped placeholder.
  attr :e, :map, required: true
  attr :i, :integer, required: true

  defp chapter_media(assigns) do
    ~H"""
    <div
      :if={@e.video != ""}
      class="relative rounded-xl overflow-hidden bg-o-ink aspect-[4/5] w-full max-w-xs md:max-w-none order-first md:order-none"
    >
      <video
        class="clip w-full h-full object-cover"
        data-src={@e.video}
        poster={@e.photo != "" && @e.photo}
        muted
        loop
        playsinline
        preload="none"
      ></video>
      <div
        class="absolute inset-x-0 bottom-0 p-3 pt-10 text-white text-sm font-semibold"
        style="background: linear-gradient(transparent, rgba(0,0,0,.75))"
      >
        {if @e.caption != "", do: @e.caption, else: @e.title}
      </div>
      <button
        type="button"
        class="snd absolute top-2 right-2 rounded-full bg-black/60 text-white text-xs font-o-mono px-3 py-1.5"
        aria-label="Turn sound on"
      >🔇 Tap for sound</button>
    </div>
    <img
      :if={@e.video == "" && @e.photo != ""}
      src={@e.photo}
      alt={@e.title}
      loading="lazy"
      class="relative rounded-xl overflow-hidden aspect-[4/5] w-full max-w-xs md:max-w-none order-first md:order-none object-cover"
    />
    <div
      :if={@e.video == "" && @e.photo == ""}
      class="relative rounded-xl overflow-hidden aspect-[4/5] w-full max-w-xs md:max-w-none order-first md:order-none ph grid place-items-center text-center font-o-mono text-xs text-o-muted p-3"
    >
      <span><span class="block text-3xl mb-1">▶</span>Clip {@i + 1}<br />add video here</span>
    </div>
    """
  end
end
