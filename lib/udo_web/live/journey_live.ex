defmodule UdoWeb.JourneyLive do
  use UdoWeb, :live_view

  # /journey — Jay's story page, design copied from testPages/the-journey.html (same way as ContactLive).
  # The company name comes from Udo.SiteVariables (set on /a/sitesettings).
  # Page colors use the "o-" Tailwind names (see app.css); their vars are set on #journey-page.

  # ============ EDIT HERE ============
  # @video_src: URL of the 60 sec selfie video. @video_poster: a still photo of Jay (optional).
  # @story: one map per chapter, shown in this order. "%{company}" becomes the company name.
  # media = list of photos/videos, swipeable left/right in the chapter's box:
  #   %{type: :photo, src: "/images/Journey/x.jpg", alt: "..."}
  #   %{type: :video, src: "https://...mp4", poster: "/images/Journey/x.jpg"}
  # Old keys still work: video = clip URL, photo = image (or the clip's poster).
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
      text: "Kept doing programing jobs.  Then started looking into busienss acquisitons.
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
      title: "I gave up in Mid 2026",
      text:
        " My long time investor who offered funding left me, Not havin someone to talk to who understand business was isolating expeirence. 
          <br/><br/>
          Looking at how the large firms are using robots & flying robots for delivery is depressing, if they have done in it in one city they will be able to do it in other cities as well.
          <br/><br/>
          Yes they are profiting on the backs of people by exploiting them because economy is tough. 
          <br/><br/>
          Why I'm putting so much work into this when nobody may may not ues it at all. 
          <br/><br/>
          The silicon valley companies have Billions or dollars and im nothing they can crush me. 
          <br/><br/>

          By this time i hvae figured out some decent jobs / work that im confident that will put decent food on the table. 
          <br/><br/>
          Even if this is build it wont significatly make a change in someone (driver's ) life. 
          Yes it could make a change in the restaurant owners life , and the customer's life. 
          <br/><br/>
          I almost gave up , but then I had to keep going bc who knows that few dollars extra in someones pocket could make a differnce in his / her life.  Some single mom who can only work few hours in the evening when his /her kid is not awake. 

"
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
      text: "Nights and weekends, one tutorial at a time, until I could build the thing myself.
      <br/>
      I now think that God exists, he has his own plans. 
      "
    },
    %{
      date: "2023",
      tag: "Naming",
      title: "Finding the name is hard ",
      text: "Nights and weekends, one tutorial at a time, until I could build the thing myself.",
      media: [
        %{
          type: :photo,
          src: "/images/Journey/NameNapkin.jpg",
          alt: "Napkin with early name ideas: Tola, UDO, Costen"
        }
      ]
    },
    %{
      date: "2024",
      tag: "Building",
      title: "The first version of %{company}",
      text: "--- open books on every transaction, and drivers keeping 100% of tips."
    },
    %{
      date: "2024",
      tag: "Community",
      title: "Knocking on restaurant doors",
      text: "First conversations with owners across DC. Add a story or a quote from one of them."
    },

    %{
      date: "2024",
      tag: "Community",
      title: "-",
      text: " Thanks following drivers for their comments online:
      <br/><br/>
      https://www.youtube.com/@Mr.Betonyou
      <br/><br/>
      <br/><br/>
      <br/><br/>

      First conversations with owners across DC. Add a story or a quote from one of them."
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
        e = %{e | title: String.replace(e.title, "%{company}", company)}
        Map.put(e, :media, media(e))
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
      /* Visible by default, so the page looks complete before the socket connects. The hook marks only
         sections well below the screen as "pending"; they fade in when scrolled to. */
      #journey-page .reveal { transition: opacity .6s, transform .6s; }
      #journey-page .reveal.pending:not(.in) { opacity: 0; transform: translateY(18px); }
      @keyframes journey-ring { 0% { box-shadow: 0 0 0 0 color-mix(in srgb, var(--accent) 45%, transparent) } 100% { box-shadow: 0 0 0 22px transparent } }
      #journey-page .ring { animation: journey-ring 2s infinite; }
      @media (prefers-reduced-motion: reduce) { #journey-page .reveal { opacity: 1; transform: none; transition: none; } #journey-page .ring { animation: none; } }
      #journey-page .ph { background: repeating-linear-gradient(135deg, var(--tint) 0 12px, var(--paper) 12px 24px); }
      #journey-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      #journey-page dialog { border: 0; padding: 0; background: transparent; max-width: min(92vw, 520px); width: 100%; margin: auto; }
      #journey-page dialog::backdrop { background: rgba(0,0,0,.7); }
      #journey-page #photoDlg { max-width: 100vw; max-height: 100vh; width: 100vw; height: 100vh; background: #000; }
      #journey-page .track { scrollbar-width: none; }
      #journey-page .track::-webkit-scrollbar { display: none; }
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

      <dialog id="photoDlg" aria-label="Photo">
        <img id="photoBig" alt="" class="w-full h-full object-contain" />
        <button
          id="closePhoto"
          type="button"
          class="absolute top-3 right-3 w-10 h-10 rounded-full bg-black/60 text-white text-lg"
          aria-label="Close"
        >✕</button>
        <button
          id="photoPrev"
          type="button"
          class="absolute left-3 top-1/2 -translate-y-1/2 w-11 h-11 rounded-full bg-black/60 text-white text-2xl"
          aria-label="Previous photo"
          hidden
        >‹</button>
        <button
          id="photoNext"
          type="button"
          class="absolute right-3 top-1/2 -translate-y-1/2 w-11 h-11 rounded-full bg-black/60 text-white text-2xl"
          aria-label="Next photo"
          hidden
        >›</button>
      </dialog>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".JourneyPage">
      export default {
        mounted() {
          const root = this.el, $ = id => root.querySelector('#' + id);

          // scroll reveal: only sections more than 100px below the screen fade in. Anything on (or near) the
          // screen stays visible, so nothing blinks when the socket connects, even after a reload halfway down.
          const io = new IntersectionObserver(es => es.forEach(x => { if (x.isIntersecting) { x.target.classList.add('in'); io.unobserve(x.target); } }), { threshold: .12 });
          if (!window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
            root.querySelectorAll('.reveal').forEach(el => {
              if (el.getBoundingClientRect().top > window.innerHeight + 100) { el.classList.add('pending'); io.observe(el); }
            });
          }

          // big video (Jay's message, or a chapter clip)
          const dlg = $('vid'), player = $('player'), noVid = $('noVid');
          const openVideo = src => {
            dlg.showModal();
            if (src) { player.hidden = false; noVid.hidden = true; if (player.getAttribute('src') !== src) player.src = src; player.play().catch(() => {}); }
            else { player.hidden = true; noVid.hidden = false; }
          };
          $('playBtn').addEventListener('click', () => openVideo(root.dataset.videoSrc));
          const closeV = () => { player.pause(); dlg.close(); };
          $('closeVid').addEventListener('click', closeV);
          dlg.addEventListener('click', e => { if (e.target === dlg) closeV(); });

          // full-screen photo; ‹ › step through the same chapter's photos
          const pDlg = $('photoDlg'), big = $('photoBig'), pPrev = $('photoPrev'), pNext = $('photoNext');
          let photos = [], at = 0;
          const showPhoto = i => {
            at = (i + photos.length) % photos.length;
            big.src = photos[at].src; big.alt = photos[at].alt;
            pPrev.hidden = pNext.hidden = photos.length < 2;
          };
          pDlg.addEventListener('click', e => {
            if (e.target === pPrev) showPhoto(at - 1);
            else if (e.target === pNext) showPhoto(at + 1);
            else pDlg.close();
          });

          // chapter carousels: one click listener for zoom, play and arrows
          root.addEventListener('click', e => {
            const zoom = e.target.closest('.zoom'), play = e.target.closest('.playclip');
            const arrow = e.target.closest('.prev, .next');
            if (zoom) {
              photos = [...zoom.closest('.track').querySelectorAll('.zoom img')];
              showPhoto(photos.indexOf(zoom.querySelector('img')));
              pDlg.showModal();
            } else if (play) openVideo(play.dataset.src);
            else if (arrow) {
              const track = arrow.closest('.carousel').querySelector('.track');
              track.scrollBy({ left: (arrow.matches('.next') ? 1 : -1) * track.clientWidth, behavior: 'smooth' });
            }
          });

          // active dot follows the swipe (scroll doesn't bubble, so listen in capture phase)
          let ticking = false;
          this.onScroll = e => {
            const track = e.target;
            if (!(track instanceof Element) || !track.matches('.track') || ticking) return;
            ticking = true;
            requestAnimationFrame(() => {
              const idx = Math.round(track.scrollLeft / track.clientWidth);
              track.closest('.carousel').querySelectorAll('.dot').forEach((d, i) => { d.style.opacity = i === idx ? 1 : .5; });
              ticking = false;
            });
          };
          root.addEventListener('scroll', this.onScroll, true);

          this.observers = [io];
        },
        destroyed() {
          (this.observers || []).forEach(o => o.disconnect());
          this.el.removeEventListener('scroll', this.onScroll, true);
        }
      }
    </script>
    """
  end

  # A chapter's photos/videos as a swipeable carousel, or a striped placeholder.
  # Public only so the test can render it with 1 or 2 items.
  @doc false
  attr :e, :map, required: true
  attr :i, :integer, required: true

  def chapter_media(assigns) do
    ~H"""
    <div class="carousel relative rounded-xl overflow-hidden aspect-[4/5] w-full max-w-xs md:max-w-none order-first md:order-none">
      <div
        :if={@e.media == []}
        class="ph w-full h-full grid place-items-center text-center font-o-mono text-xs text-o-muted p-3"
      >
        <span><span class="block text-3xl mb-1">▶</span>Clip {@i + 1}<br />add video here</span>
      </div>
      <div
        :if={@e.media != []}
        class="track flex h-full overflow-x-auto snap-x snap-mandatory overscroll-x-contain"
        tabindex="0"
        role="region"
        aria-roledescription="carousel"
        aria-label={@e.title}
      >
        <div :for={m <- @e.media} class="relative shrink-0 w-full h-full snap-center">
          <button
            :if={m.type == :photo}
            type="button"
            class="zoom w-full h-full"
            aria-label="Open photo full screen"
          >
            <img
              src={m.src}
              alt={m[:alt] || @e.title}
              loading="lazy"
              class="w-full h-full object-cover"
            />
          </button>
          <div :if={m.type == :video} class="w-full h-full bg-o-ink">
            <img
              :if={m[:poster] not in [nil, ""]}
              src={m.poster}
              alt=""
              loading="lazy"
              class="w-full h-full object-cover"
            />
            <span :if={m[:poster] in [nil, ""]} class="absolute inset-0 ph"></span>
            <button
              type="button"
              class="playclip absolute inset-0 grid place-items-center"
              data-src={m.src}
              aria-label="Play clip"
            >
              <span class="w-14 h-14 rounded-full bg-o-accent text-o-accentfg grid place-items-center shadow-lg">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5v14l11-7z" /></svg>
              </span>
            </button>
            <div
              class="absolute inset-x-0 bottom-0 p-3 pt-10 text-white text-sm font-semibold pointer-events-none"
              style="background: linear-gradient(transparent, rgba(0,0,0,.75))"
            >
              {if m[:caption] not in [nil, ""], do: m.caption, else: @e.title}
            </div>
          </div>
        </div>
      </div>
      <%= if length(@e.media) > 1 do %>
        <button
          type="button"
          class="prev hidden md:flex absolute left-2 top-1/2 -translate-y-1/2 w-9 h-9 rounded-full bg-black/60 text-white text-xl items-center justify-center"
          aria-label="Previous"
        >‹</button>
        <button
          type="button"
          class="next hidden md:flex absolute right-2 top-1/2 -translate-y-1/2 w-9 h-9 rounded-full bg-black/60 text-white text-xl items-center justify-center"
          aria-label="Next"
        >›</button>
        <div class="absolute bottom-2 inset-x-0 flex justify-center gap-1.5 pointer-events-none">
          <span
            :for={{_m, j} <- Enum.with_index(@e.media)}
            class="dot w-2 h-2 rounded-full bg-white shadow"
            style={"opacity: #{if j == 0, do: 1, else: 0.5}"}
          ></span>
        </div>
      <% end %>
    </div>
    """
  end

  # A chapter's media list. Old chapters may still use video:/photo:/caption: keys.
  defp media(%{media: media}) when is_list(media), do: media

  defp media(e) do
    video = Map.get(e, :video, "")
    photo = Map.get(e, :photo, "")

    cond do
      video != "" ->
        [%{type: :video, src: video, poster: photo, caption: Map.get(e, :caption, "")}]

      photo != "" ->
        [%{type: :photo, src: photo, alt: e.title}]

      true ->
        []
    end
  end
end
