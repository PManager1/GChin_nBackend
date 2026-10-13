defmodule UdoWeb.HomeLive do
  use UdoWeb, :live_view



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
       show_footer: true
     ), layout: {UdoWeb.Layouts, :app}}
  end


  @impl true
  def render(assigns) do
    ~H"""
    <div class="bg-stone-100 text-gray-900">
      <%!-- Hero --%>
      <section class="bg-white">
        <div class="max-w-7xl mx-auto px-4 py-12 md:py-20">
          <p class="text-sm font-semibold uppercase tracking-widest text-orange-600">Why {Udo.SiteVariables.company_name()} exists</p>
          <h1 class="mt-3 text-4xl md:text-5xl font-bold leading-tight max-w-3xl">
            The people who bring your food deserve a fair deal.
          </h1>
          <p class="mt-6 text-lg text-gray-600 max-w-2xl">
            Groceries and restaurant delivery in DC, where more of every order goes to the worker
            and you never pay marked-up prices.

            <br/><br/>

            Take control into your hands.

          </p>
          <div class="mt-8 flex flex-wrap gap-4">
            <a href="/shop" class="rounded-full bg-orange-600 px-6 py-3 font-semibold text-white shadow-sm hover:bg-orange-700">
              Order Now
            </a>
            <a href="/drivers" class="rounded-full border-2 border-orange-600 px-6 py-3 font-semibold text-orange-600 hover:bg-orange-50">
              Become a Driver
            </a>
          </div>
        </div>
      </section>

      <%!-- The workers --%>
      <section class="max-w-7xl mx-auto px-4 py-16">
        <div class="max-w-3xl">
          <h2 class="text-3xl font-bold">Who's at your door</h2>
          <p class="mt-4 text-lg text-gray-700">
            The person at your door with your groceries is often a single parent fitting work around
            school pickup, or a caregiver who can't take a 9-to-5 job. Many are doing delivery because
            they have to. On the big apps, too many of them take home less than minimum wage once you
            count their waiting time and gas.<a href="#ref-3" class="align-super text-sm text-orange-600 underline">[3]</a>
          </p>
          <p class="mt-4 text-lg text-gray-700">
            We think that's wrong. We also think it's bad business.
          </p>
        </div>
      </section>

      <%!-- The numbers --%>
      <section class="bg-white">
        <div class="max-w-7xl mx-auto px-4 py-16">
          <h2 class="text-3xl font-bold">The numbers are hard to ignore</h2>
          <div class="mt-8 grid gap-6 md:grid-cols-2">
            <div class="rounded-2xl bg-stone-100 p-8">
              <p class="text-5xl font-bold text-orange-600">37%</p>
              <p class="mt-3 text-gray-700">
                of American adults couldn't cover a surprise $400 expense with cash.
              </p>
              <p class="mt-2 text-sm text-gray-500">
                Federal Reserve, 2025 <a href="#ref-1" class="text-orange-600 underline">[1]</a>
              </p>
            </div>
            <div class="rounded-2xl bg-stone-100 p-8">
              <p class="text-5xl font-bold text-orange-600">6 in 10</p>
              <p class="mt-3 text-gray-700">Americans live paycheck to paycheck.</p>
              <p class="mt-2 text-sm text-gray-500">
                Source name here <a href="#ref-2" class="text-orange-600 underline">[2]</a>
              </p>
            </div>
          </div>

          <figure class="mt-12 max-w-3xl border-l-4 border-orange-600 pl-6">
            <blockquote class="text-2xl font-semibold italic">
              "Income inequality will take this country down."
            </blockquote>
            <figcaption class="mt-3 text-gray-600">
              John Morgan, founder of Morgan &amp; Morgan ·
              <a
                href="https://youtu.be/omE3wmi0uJQ?t=1706"
                target="_blank"
                rel="noopener noreferrer"
                class="text-orange-600 underline hover:text-orange-700"
              >
                watch
              </a>
            </figcaption>
          </figure>

          <p class="mt-8 max-w-3xl text-lg text-gray-700">
            When the people doing the work can't get by, everyone in the community feels it. Paying
            workers fairly isn't charity. It's how a city stays strong.
          </p>
        </div>
      </section>

      <%!-- Why we built it --%>
      <section class="max-w-7xl mx-auto px-4 py-16">
        <div class="max-w-3xl">
          <h2 class="text-3xl font-bold">Why we built {Udo.SiteVariables.company_name()}</h2>
          <p class="mt-4 text-lg text-gray-700">
            DoorDash, Uber Eats, and Instacart are billion-dollar companies. Yet the people who
            actually do their deliveries often don't earn enough to cover the basics. We don't think
            that's fair. So we built {Udo.SiteVariables.company_name()} the other way around.
          </p>
        </div>

        <div class="mt-10 grid gap-6 md:grid-cols-3">
          <div class="rounded-2xl bg-white p-8 shadow-sm">
            <h3 class="text-xl font-bold">Workers get the most</h3>
            <p class="mt-3 text-gray-700">
              More of every order goes to the person who shops and delivers it.
            </p>
          </div>
          <div class="rounded-2xl bg-white p-8 shadow-sm">
            <h3 class="text-xl font-bold">You pay less</h3>
            <p class="mt-3 text-gray-700">
              No marked-up menu or grocery prices. You pay what the store charges.
            </p>
          </div>
          <div class="rounded-2xl bg-white p-8 shadow-sm">
            <h3 class="text-xl font-bold">Local to DC</h3>
            <p class="mt-3 text-gray-700">Your neighbors deliver to your neighbors.</p>
          </div>
        </div>

        <p class="mt-10 max-w-3xl text-lg text-gray-700">
          It's simple: when the middleman takes less, the worker earns more and you save more.
        </p>
      </section>

      <%!-- David vs Goliath --%>
      <section class="bg-orange-50">
        <div class="max-w-7xl mx-auto px-4 py-12 md:py-20 text-center">
          <h2 class="text-4xl font-bold text-orange-600">David vs. Goliath</h2>
          <p class="mx-auto mt-6 max-w-2xl text-lg text-gray-700">
            They're the giants. We're the underdog, and we're proud of it. We've lived through hard
            times, and that made us more empathetic. We built {Udo.SiteVariables.company_name()} around that.
          </p>
          <p class="mx-auto mt-6 max-w-2xl text-2xl font-semibold">
            Every order is a vote. When you choose {Udo.SiteVariables.company_name()}, you save money and the worker gets paid
            more. That's how David wins.
          </p>
          <div class="mt-10 flex flex-wrap justify-center gap-4">
            <a href="/shop" class="rounded-full bg-orange-600 px-6 py-3 font-semibold text-white shadow-sm hover:bg-orange-700">
              Order Now
            </a>
            <a href="/drivers" class="rounded-full border-2 border-orange-600 bg-white px-6 py-3 font-semibold text-orange-600 hover:bg-orange-100">
              Become a Driver
            </a>
          </div>
        </div>
      </section>

      <%!-- Sources: replace each "#" with the real link and fill in the title --%>
      <section id="sources" class="max-w-7xl mx-auto px-4 py-12">
        <h2 class="text-lg font-bold">Sources</h2>
        <ol class="mt-4 list-decimal space-y-2 pl-5 text-sm text-gray-600">
          <li id="ref-1">
            <a
              href="https://www.federalreserve.gov/newsevents/pressreleases/other20260513a.htm"
              target="_blank"
              rel="noopener noreferrer"
              class="underline hover:text-orange-600"
            >
              Federal Reserve, Economic Well-Being of U.S. Households in 2025
            </a>
          </li>
          <li id="ref-2">
            <a href="#" target="_blank" rel="noopener noreferrer" class="underline hover:text-orange-600">
              Paycheck-to-paycheck source — add title and link
            </a>
          </li>
          <li id="ref-3">
            <a href="#" target="_blank" rel="noopener noreferrer" class="underline hover:text-orange-600">
              Delivery worker earnings source — add title and link
            </a>
          </li>
          <li id="ref-4">
            <a
              href="https://youtu.be/omE3wmi0uJQ?t=1706"
              target="_blank"
              rel="noopener noreferrer"
              class="underline hover:text-orange-600"
            >
              John Morgan quote — add video title
            </a>
          </li>
        </ol>
      </section>
    </div>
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
