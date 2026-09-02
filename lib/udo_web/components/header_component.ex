defmodule UdoWeb.HeaderComponent do
  use UdoWeb, :live_component


  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       show_address_modal: false,
       show_signin_modal: false,
       auth_stage: :entry,
       auth_mode: :phone,
       phone: "",
       email: "",
       otp: ["", "", "", "", "", ""],
       loading: false,
       message: nil
     )}
  end


  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <header class="border-b border-base-200 bg-base-100 px-4 py-3 sm:px-6">
        <div class="mx-auto flex max-w-7xl items-center justify-between gap-4">


        <button
          type="button"
          phx-click="toggle_sidebar"
          phx-target={@myself}
          class="p-2 rounded-lg hover:bg-gray-100 transition cursor-pointer"
        >
          <svg class="w-6 h-6 text-gray-800" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M4 6h16M4 12h16M4 18h16" />
          </svg>
        </button>

        <!-- Logo & Search Bar -->
          <div class="flex items-center gap-6 flex-1 max-w-xl">
            <.link navigate={~p"/"} class="text-xl font-bold tracking-tight shrink-0">
              <span class="text-orange-500">U-</span><span class="text-gray-800">DO</span>
            </.link>

            <!-- Search Bar -->
            <div class="flex-1 hidden sm:block">
              <div class="relative">
                <span class="absolute inset-y-0 left-0 flex items-center pl-3 pointer-events-none opacity-50">
                  <.icon name="hero-magnifying-glass" class="size-4" />
                </span>
                <input
                  type="text"
                  placeholder="Search grocery stores or items..."
                  class="w-full pl-9 pr-4 py-2 text-sm bg-base-200 border border-transparent rounded-full focus:outline-none focus:border-primary focus:bg-base-100 transition shadow-inner"
                />
              </div>
            </div>
          </div>


            <!-- pickup / delivery toggle -->

            <div class="grid flex-shrink-0 cursor-pointer grid-cols-2 gap-0.5 rounded-full border border-[#e5e5e5] bg-gray-100 p-0.5 shadow-inner">
                <button
                    type="button"
                    phx-click="set_delivery_mode"
                    phx-target={@myself}
                    phx-value-mode="delivery"
                    class={[
                      "cursor-pointer rounded-full px-4 py-2 text-center text-xs font-semibold transition-all duration-200",
                      if(@delivery_mode == :delivery, do: "bg-white text-orange-600 shadow-lift", else: "text-gray-500 hover:text-gray-700")
                    ]}
                  >
                    Delivery
                  </button>

                  <button
                    type="button"
                    phx-click="set_delivery_mode"
                    phx-target={@myself}
                    phx-value-mode="pickup"
                    class={[
                      "cursor-pointer rounded-full px-4 py-2 text-center text-xs font-semibold transition-all duration-200",
                      if(@delivery_mode == :pickup, do: "bg-white text-orange-600 shadow-lift", else: "text-gray-500 hover:text-gray-700")
                    ]}
                  >
                    Pickup
                  </button>
              </div>

          <!-- Delivery Address -->
          <div class="hidden md:flex items-center">
            <button
              type="button"
              phx-click="open_address_modal"
              phx-target={@myself}
              class="flex items-center gap-2 text-sm opacity-80 bg-base-200 px-3 py-1.5 rounded-full cursor-pointer hover:bg-base-300 transition"
            >
              <.icon name="hero-map-pin" class="size-4 text-primary" />
              <span class="font-medium">{assigns[:current_address] || "Set delivery location"}</span>
              <.icon name="hero-chevron-down" class="size-3 opacity-60" />
            </button>
          </div>


          <button
            type="button"
            phx-click="open_schedule_modal"
            phx-target={@myself}
            class="flex items-center gap-1.5 px-3 py-1.5 rounded-full bg-gray-100 hover:bg-gray-200 text-sm font-semibold text-gray-800 transition cursor-pointer"
          >
            <svg class="w-4 h-4 text-gray-600" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M8 7V3m8 4V3m-9 8h10M5 21h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v12a2 2 0 002 2z" />
            </svg>
            <span>Schedule Delivery</span>
          </button>




          <!-- Right Side Nav Actions -->
          <div class="flex items-center gap-3">
            <.link navigate={~p"/"} class="hidden lg:flex items-center gap-1.5 px-3 py-2 text-sm font-medium hover:bg-base-200 rounded-lg transition">
              <.icon name="hero-clipboard-document-list" class="size-5 opacity-75" />
              <span>Orders</span>
            </.link>

            <div class="flex items-center gap-3">
              <button
                type="button"
                phx-click="toggle_cart"
                phx-target={@myself}
                class="relative p-2.5 hover:bg-gray-100 rounded-full transition cursor-pointer flex items-center justify-center"
              >
                <svg class="w-6 h-6 text-gray-800" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                  <path stroke-linecap="round" stroke-linejoin="round" d="M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.293 2.293c-.63.63-.184 1.707.707 1.707H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z" />
                </svg>
                <span :if={Map.get(assigns, :cart_count, 0) > 0} class="absolute top-0 right-0 bg-[#B7410E] text-white text-[10px] rounded-full h-4 w-4 flex items-center justify-center font-bold">
                  {@cart_count}
                </span>
              </button>
            </div>




            <!-- Sign In / Sign Up buttons -->
            <div class="flex flex-shrink-0 items-center gap-2 ml-2">
              <button type="button" phx-click="open_signin_modal" phx-target={@myself} class="text-sm font-semibold text-black transition hover:text-orange-500 px-3 py-2 cursor-pointer">
                Sign In
              </button>
              <button type="button" phx-click="open_signup_modal" phx-target={@myself} class="rounded-full bg-orange-500 px-4 py-1.5 text-sm font-bold text-white transition hover:bg-orange-600 shadow-md cursor-pointer">
                Sign Up
              </button>
            </div>


            <!-- drop down links start -->
             <div class="dropdown dropdown-end">
              <div tabindex="0" role="button" class="flex items-center gap-2 p-1.5 hover:bg-base-200 rounded-full transition cursor-pointer">
                <div class="w-8 h-8 rounded-full bg-primary/10 text-primary flex items-center justify-center font-bold text-sm">
                  {String.at(assigns[:current_user] || "G", 0)}
                </div>
              </div>

              <ul tabindex="0" class="dropdown-content z-[1] menu p-2 shadow-lg bg-base-100 rounded-box w-52 border border-base-200 mt-2">
                <li class="menu-title px-4 py-2 text-xs opacity-50 uppercase tracking-wider">Account</li>
                <li><.link navigate={~p"/profile"} class="flex items-center gap-2"><.icon name="hero-user" class="size-4" /> Profile</.link></li>
                <li><.link navigate={~p"/settings"} class="flex items-center gap-2"><.icon name="hero-ticket" class="size-4" /> Settings</.link></li>
                <li><.link navigate={~p"/"} class="flex items-center gap-2"><.icon name="hero-trophy" class="size-4" /> Login / Logout</.link></li>
                <div class="divider my-1"></div>
                <li><button class="text-error flex items-center gap-2"><.icon name="hero-arrow-right-start-on-rectangle" class="size-4" /> Log out</button></li>
              </ul>
            </div>
            <!-- drop down links end -->

              <!-- NEW TEST start -->
              <div class="relative flex items-center gap-4">
                  <%= if assigns[:current_user] do %>
                    <!-- User Profile Dropdown -->
                    <div class="relative" x-data="{ open: false }">
                      <button @click="open = !open" class="flex items-center gap-2 text-sm font-medium focus:outline-none">
                        <span><%= @current_user.phone || @current_user.email %></span>
                        <.icon name="hero-chevron-down" class="w-4 h-4" />
                      </button>

                      <!-- Dropdown Menu items -->
                      <div x-show="open" @click.away="open = false" class="absolute right-0 mt-2 w-48 bg-white border border-gray-200 rounded-md shadow-lg py-1 z-50">
                        <.link href={~p"/settings"} class="block px-4 py-2 text-sm text-gray-700 hover:bg-gray-100">
                          Settings
                        </.link>
                        <.link href={~p"/logout"} method="delete" class="block px-4 py-2 text-sm text-red-600 hover:bg-gray-100">
                          Sign out
                        </.link>
                      </div>
                    </div>
                  <% else %>
                    <!-- Fallback Sign In / Sign Up buttons -->
                    <button phx-click="open_signin_modal" class="...">
                      Sign In
                    </button>
                  <% end %>
                </div>



              <!-- NEW TEST end -->


          </div>
        </div>
      </header>

     <!-- (CART OPENER)  -->
      <!-- 3. Cart Slide-out Drawer (Right Side Overlay) -->
        <%= if @show_cart do %>
          <div class="fixed inset-0 z-40 bg-black/20 backdrop-blur-xs" phx-click="close_cart" phx-target={@myself}></div>
        <% end %>

        <div class={"fixed top-0 right-0 bottom-0 z-50 w-full max-w-md bg-white shadow-2xl transform transition-transform duration-300 ease-out flex flex-col " <> if(@show_cart, do: "translate-x-0", else: "translate-x-full")}>
          <!-- Drawer Header -->
          <div class="flex items-center justify-between px-6 py-5 border-b border-gray-100">

            <h2 class="text-xl font-bold text-gray-900">Your Cart</h2>
            <button
              phx-click="close_cart"
              phx-target={@myself}
              class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer"
            >
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
              </svg>
            </button>
          </div>

          <!-- Drawer Body -->
          <div class="flex-1 flex flex-col items-center justify-center px-6 py-12 text-center">
            <div class="mb-4 text-5xl">🛒</div>
            <h3 class="text-lg font-bold text-black mb-1">Your cart is empty</h3>
            <p class="text-sm text-gray-500 mb-6">Add items from a store to get started</p>

            <button
              phx-click="close_cart"
              phx-target={@myself}
              class="px-6 py-3 rounded-xl bg-[#B7410E] hover:bg-[#9A360B] text-white font-semibold text-sm transition cursor-pointer shadow-sm"
            >
              Browse stores
            </button>
          </div>
        </div>

      <!-- (Schedule Delivery)  -->
        <%= if @show_schedule_modal do %>
          <div class="fixed inset-0 z-[100] flex items-center justify-center p-4">
            <!-- Backdrop -->
            <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close_schedule_modal"></div>

            <div class="relative w-full max-w-lg bg-white rounded-3xl shadow-2xl overflow-hidden animate-[fadeIn_0.2s_ease-out]">
              <div class="flex items-center justify-between px-6 py-4 border-b border-gray-100">
                <h3 class="text-xl font-extrabold text-black">Schedule Delivery</h3>
                <button
                  phx-click="close_schedule_modal"
                  phx-target={@myself}
                  class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer"
                >
                  <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                    <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
                  </svg>
                </button>
              </div>

              <!-- Modal Body -->
              <div class="px-6 py-8 text-center text-sm text-gray-500">
                <p>Schedule selection interface goes here.</p>
              </div>

              <div class="px-6 py-4 border-t border-gray-100 bg-white">
                <button
                  phx-click="close_schedule_modal"
                  class="w-full h-12 rounded-xl bg-[#B7410E] hover:bg-[#9A360B] text-white font-semibold text-sm transition cursor-pointer"
                >Confirm Schedule</button>
              </div>
            </div>
          </div>
        <% end %>


      <!-- LEFT SIDE BAR OPEN CLOSE -->
        <!-- Sidebar Panel -->
        <div class={"fixed top-20 left-0 bottom-0 z-50 w-72 bg-white shadow-xl transform transition-transform duration-200 ease-out " <> if(@sidebar_open, do: "translate-x-0", else: "-translate-x-full")}>
          <div class="p-6 space-y-2">
            <!-- Home Link -->
            <.link navigate={~p"/"} class="flex items-center gap-3 px-4 py-3 rounded-2xl bg-red-50 text-red-600 font-semibold text-base transition">
              <span class="text-xl">🏠</span>
              <span>Home</span>
            </.link>

            <!-- Grocery Link -->
            <.link navigate={~p"/grocery"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
              <span class="text-xl">🛒</span>
              <span>Grocery</span>
            </.link>

            <!-- Retail Link -->
            <.link navigate={~p"/retail"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
              <span class="text-xl">🛍️</span>
              <span>Retail</span>
            </.link>

            <!-- Convenience Link -->
            <.link navigate={~p"/convenience"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
              <span class="text-xl">⏱️</span>
              <span>Convenience</span>
            </.link>

            <!-- Browse All Link -->
            <.link navigate={~p"/browse"} class="flex items-center gap-3 px-4 py-3 rounded-2xl hover:bg-gray-100 text-gray-800 font-semibold text-base transition">
              <span class="text-xl">🔍</span>
              <span>Browse All</span>
            </.link>
          </div>
        </div>




      <!-- Sign In Modal markup right here so it floats over everything when triggered -->

       <%= if @show_signin_modal do %>
        <div class="fixed inset-0 z-[100] flex items-center justify-center p-4">
          <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close_signin_modal" phx-target={@myself}></div>
          <div class="relative w-full max-w-md bg-white rounded-2xl shadow-xl p-8 md:p-10 overflow-y-auto max-h-[90vh]">

            <!-- Hidden form for browser session cookie handoff -->
           <form id="login-form" action={~p"/session"} method="post" phx-trigger-action={@trigger_submit}>
              <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
              <input type="hidden" name="login_token" value={@pending_login_token} />
            </form>



            <%= if @message do %>
              <div class="mb-4 px-4 py-3 bg-red-50 border border-red-200 rounded-xl text-sm font-semibold text-red-600 text-center">
                {@message}
              </div>
            <% end %>

            <button type="button" phx-click="close_signin_modal" phx-target={@myself} class="absolute top-4 right-4 w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition z-10 cursor-pointer" aria-label="Close">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" /></svg>
            </button>

            <%= if @auth_stage == :otp do %>
              <button type="button" phx-click="set_stage" phx-value-stage="entry" phx-target={@myself} class="absolute top-4 left-4 w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-700 transition z-10 cursor-pointer" aria-label="Back">
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7" /></svg>
              </button>
            <% end %>

            <div class="text-center mb-6 mt-2 px-8">
              <h1 class="text-4xl font-bold mb-2"><span class="text-orange-500">U-</span><span class="text-black">DO</span></h1>
              <h2 class="text-2xl font-semibold text-gray-900">
                <%= if @auth_stage == :otp do %>
                  Verify your {if @auth_mode == :phone, do: "phone", else: "email"}
                <% else %>
                  Sign in with your {@auth_mode}
                <% end %>
              </h2>
              <p class="text-gray-500 mt-2">We'll send you a verification code</p>
            </div>

            <%= if @auth_stage == :entry do %>
              <%= if @auth_mode == :phone do %>
                <.form for={%{}} phx-submit="send_code" phx-target={@myself}>
                  <div class="space-y-1">
                    <label class="block text-sm font-medium text-gray-700">Phone Number</label>
                    <input
                      type="text"
                      name="phone"
                      id="phone-input"
                      phx-hook="PhoneMask"
                      maxlength="12"
                      placeholder="202-334-3333"
                      class={"w-full px-4 py-3 rounded-xl border outline-none transition " <> if(@phone_error, do: "border-orange-500 text-orange-600", else: "border-gray-300 focus:border-black")}
                    />
                    <p id="phone-error-msg" class="text-xs text-orange-500 mt-1 hidden">
                      Phone number must be exactly 10 digits.
                    </p>
                  </div>

                  <button type="submit" class="mt-5 w-full bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3.5 px-6 rounded-lg text-lg transition duration-300 shadow-md flex items-center justify-center gap-2 cursor-pointer">
                    <span>Send me OTP</span>
                  </button>
                </.form>

                <button type="button" phx-click="demo_login" phx-target={@myself} class="mt-3 w-full bg-gray-800 hover:bg-gray-900 text-white font-semibold py-3 px-6 rounded-lg text-base transition duration-300 shadow-md flex items-center justify-center gap-2 cursor-pointer">
                  Test/Demo login
                </button>

                <div class="mt-6 flex items-center gap-3">
                  <div class="flex-1 h-px bg-gray-200"></div>
                  <span class="text-gray-400 text-sm font-medium">OR</span>
                  <div class="flex-1 h-px bg-gray-200"></div>
                </div>

                <div class="mt-4 text-center">
                  <button type="button" phx-click="switch_mode" phx-value-mode="email" phx-target={@myself} class="inline-flex items-center gap-2 text-orange-500 hover:text-orange-600 font-semibold text-sm transition cursor-pointer">
                    <.icon name="hero-envelope" class="size-4" />
                    Lost your phone? Send login code to your email
                  </button>
                </div>
              <% else %>
                <.form for={%{}} phx-submit="send_code" phx-target={@myself}>
                  <div>
                    <label class="block text-sm font-medium text-gray-700 mb-2">Email Address</label>
                    <input
                      type="email"
                      name="email"
                      value={@email}
                      autocomplete="email"
                      placeholder="you@example.com"
                      class="w-full px-4 py-3 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500 focus:border-transparent transition"
                    />
                  </div>

                  <button type="submit" class="mt-5 w-full bg-blue-600 hover:bg-blue-700 text-white font-semibold py-3 px-6 rounded-lg text-base transition duration-300 shadow-md flex items-center justify-center gap-2 cursor-pointer">
                    <span>Send Code to Email</span>
                  </button>
                </.form>

                <div class="mt-4 text-center">
                  <button type="button" phx-click="switch_mode" phx-value-mode="phone" phx-target={@myself} class="inline-flex items-center gap-2 text-orange-500 hover:text-orange-600 font-semibold text-sm transition cursor-pointer">
                    Use phone instead
                  </button>
                </div>
              <% end %>
            <% else %>
              <div class="text-center mb-1">
                <p class="text-sm text-gray-700">Enter the 6-digit code we sent to</p>
                <p class="text-xs font-semibold text-gray-900 mt-0.5">{if @auth_mode == :phone, do: @phone, else: @email}</p>
              </div>

              <.form for={%{}} phx-submit="verify_otp" phx-target={@myself}>
                <div class="flex gap-2 justify-center my-5">
                  <input type="text" name="otp" maxlength="6" placeholder="123456" class="w-full text-center text-2xl tracking-widest font-bold border border-gray-300 rounded-lg py-3 focus:outline-none focus:ring-2 focus:ring-orange-500" />
                </div>

                <button type="submit" class="w-full bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3.5 px-6 rounded-lg text-base transition duration-300 shadow-md cursor-pointer">
                  Verify & Login
                </button>
              </.form>

              <div class="flex items-center justify-end mt-3 text-sm">
                <button type="button" phx-click="send_code" phx-target={@myself} class="text-orange-500 hover:text-orange-600 font-semibold transition cursor-pointer">Resend code</button>
              </div>
            <% end %>

            <div class="mt-6 text-center">
              <p class="text-gray-500 text-sm leading-relaxed">By providing your details, you agree to receive a one-time verification message from U-DO. Message and data rates may apply. View our <a href="/privacy/" class="text-blue-600 font-medium hover:text-blue-800 transition">Privacy Policy</a>.</p>
            </div>

            <!-- Sign up link -->
            <p class="mt-3 text-center text-sm text-gray-500">
              Don't have an account?
              <button
                type="button"
                phx-click="open_signup_modal"
                phx-value-from="signin"
                class="font-semibold text-orange-500 hover:underline cursor-pointer"
              >Sign up</button>
            </p>

          </div>
        </div>
      <% end %>




      <!-- Address Modal -->
      <div :if={@show_address_modal} class="fixed inset-0 z-[100] flex items-center justify-center p-4">
        <div class="absolute inset-0 bg-black/50" phx-click="close_address_modal" phx-target={@myself}></div>

        <div class="relative w-full max-w-md bg-white rounded-2xl shadow-2xl overflow-hidden flex flex-col max-h-[85vh]">
          <div class="flex items-center justify-between px-5 py-3 border-b border-gray-100 flex-shrink-0">
            <h3 class="text-lg font-bold text-gray-900">Select Address</h3>
            <button
              type="button"
              phx-click="close_address_modal"
              phx-target={@myself}
              class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer"
            >
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
              </svg>
            </button>
          </div>

          <div class="p-5 flex-1 overflow-y-auto">
            <div class="relative">
              <.icon name="hero-magnifying-glass" class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-500 pointer-events-none" />
              <input
                type="text"
                name="address_query"
                value={@address_query}
                phx-keyup="search_address"
                phx-debounce="300"
                phx-target={@myself}
                placeholder="Search or enter a new address..."
                class="w-full bg-[#F3F4F6] border-none rounded-full pl-9 pr-8 py-2.5 text-sm text-gray-900 focus:outline-none focus:ring-2 focus:ring-orange-400"
                autocomplete="off"
                autofocus
              />
              <button :if={@address_query != ""} type="button" phx-click="clear_query" phx-target={@myself} class="absolute right-3 top-1/2 -translate-y-1/2 text-gray-900 cursor-pointer">&times;</button>
            </div>

            <!-- Suggestions list -->
            <div :if={length(@address_suggestions) > 0} class="mt-1 max-h-48 overflow-y-auto">
              <button
                :for={suggestion <- @address_suggestions}
                type="button"
                phx-click="update_select_address"
                phx-value-address={suggestion}
                phx-target={@myself}
                class="w-full text-left px-3 py-2 text-sm text-gray-900 hover:bg-orange-50 rounded-lg flex items-center gap-2 cursor-pointer"
              >
                <.icon name="hero-map-pin" class="w-4 h-4 text-gray-900 flex-shrink-0" />
                <span>{suggestion}</span>
              </button>
            </div>

            <p class="text-md font-bold text-black mt-6 mb-2">Saved addresses</p>

            <div :if={@saved_addresses == []} class="text-sm text-gray-900">No saved addresses yet.</div>

            <div class="max-h-64 overflow-y-auto">
              <div
                :for={a <- @saved_addresses}
                class={"flex items-center gap-2 py-3 border-b border-gray-100 #{if (a[:street] == assigns[:current_address]), do: "bg-gray-100 rounded-xl px-3 my-1", else: ""}"}
              >
                <button type="button" phx-click="select_saved_address" phx-value-address={a[:street]} phx-target={@myself} class="flex-1 min-w-0 text-left text-sm text-black hover:text-orange-600 cursor-pointer">
                  <span class="flex items-start gap-2">
                    <.icon name="hero-map-pin" class="w-4 h-4 text-black fill-current flex-shrink-0 mt-0.5" />
                    <span class="min-w-0">
                      <span :if={a[:label] && a[:label] != "none"} class="text-[10px] font-semibold uppercase tracking-wide bg-orange-100 text-orange-700 px-1.5 py-0.5 rounded-full mr-1.5 align-middle">{a[:label]}</span>
                      <span class="block text-sm font-semibold text-black break-words">{a[:street]}</span>
                      <span :if={a[:city_state_zip]} class="block text-xs text-gray-500 truncate">{a[:city_state_zip]}</span>
                      <span :if={a[:is_default]} class="block text-xs text-orange-600 font-medium">Default</span>
                    </span>
                  </span>
                </button>
              </div>
            </div>
          </div>
        </div>


        </div>




    </div>
    """
  end


  # SIGN IN start

  @impl true
  def handle_event("send_code", %{"phone" => phone}, socket) do
    case Udo.Auth.send_otp(:phone, phone) do
      {:ok, :sent} ->
        {:noreply, assign(socket, phone: phone, auth_stage: :otp, message: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Please wait a moment before requesting another code.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Couldn't send code. Check the number and try again.")}
    end
  end

  @impl true
  def handle_event("send_code", %{"email" => email}, socket) do
    case Udo.Auth.send_otp(:email, email) do
      {:ok, :sent} ->
        {:noreply, assign(socket, email: email, auth_stage: :otp, message: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Please wait a moment before requesting another code.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Couldn't send code. Check the address and try again.")}
    end
  end

  @impl true
  def handle_event("verify_otp", %{"otp" => code}, socket) do
    identifier =
      if socket.assigns.auth_mode == :phone,
        do: socket.assigns.phone,
        else: socket.assigns.email

    case Udo.Auth.verify_otp(socket.assigns.auth_mode, identifier, code) do
      {:ok, login_token} ->
        {:noreply, assign(socket, trigger_submit: true, pending_login_token: login_token, message: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Too many attempts. Please request a new code.")}
      {:error, :expired} ->
        {:noreply, assign(socket, message: "That code expired. Please request a new one.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "That code didn't match. Try again.")}
    end
  end

  @impl true
  def handle_event("switch_mode", %{"mode" => mode_str}, socket) do
    case parse_mode(mode_str) do
      {:ok, mode} -> {:noreply, assign(socket, auth_mode: mode, message: nil)}
      {:error, _} -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("set_stage", %{"stage" => stage_str}, socket) do
    case parse_stage(stage_str) do
      {:ok, stage} -> {:noreply, assign(socket, auth_stage: stage, message: nil)}
      {:error, _} -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("open_signin_modal", _params, socket) do
    {:noreply, assign(socket, show_signin_modal: true, auth_stage: :entry, message: nil)}
  end

  # @impl true
  # def handle_event("close_signin_modal", _params, socket) do
  #   {:noreply, assign(socket, show_signin_modal: false, message: nil)}
  # end

  @impl true
  def handle_event("close_signin_modal", _params, socket) do
    {:noreply, assign(socket, show_signin_modal: false, message: nil, auth_stage: :entry)}
  end

  defp parse_mode("phone"), do: {:ok, :phone}
  defp parse_mode("email"), do: {:ok, :email}
  defp parse_mode(_), do: {:error, :invalid}

  defp parse_stage("entry"), do: {:ok, :entry}
  defp parse_stage("otp"), do: {:ok, :otp}
  defp parse_stage(_), do: {:ok, :entry}



  # SIGN IN end

# SCHEDULE MODAL START
  @impl true
  def handle_event("open_schedule_modal", _params, socket) do
    {:noreply, assign(socket, show_schedule_modal: true)}
  end

  @impl true
  def handle_event("close_schedule_modal", _params, socket) do
    {:noreply, assign(socket, show_schedule_modal: false)}
  end
# SCHEDULE MODAL END

# CART START
  @impl true
  def handle_event("toggle_cart", _params, socket) do
    {:noreply, assign(socket, show_cart: !socket.assigns.show_cart)}
  end

  @impl true
  def handle_event("close_cart", _params, socket) do
    {:noreply, assign(socket, show_cart: false)}
  end

#  cart end

  @impl true
  def handle_event("open_signin_modal", _params, socket) do
    {:noreply, assign(socket, show_signin_modal: true)}
  end

  # @impl true
  # def handle_event("close_signin_modal", _params, socket) do
  #   {:noreply, assign(socket, show_signin_modal: false, auth_stage: :entry)}
  # end




  @impl true
  def handle_event("set_delivery_mode", %{"mode" => mode}, socket) do
    {:noreply, assign(socket, delivery_mode: String.to_existing_atom(mode))}
  end

  # left sidebar start

  @impl true
  def handle_event("toggle_sidebar", _params, socket) do
    {:noreply, assign(socket, sidebar_open: !socket.assigns.sidebar_open)}
  end

  @impl true
  def handle_event("close_sidebar", _params, socket) do
    {:noreply, assign(socket, sidebar_open: false)}
  end

  # left sidebar end

# def update(assigns, socket): This is the mandatory callback function invoked whenever
# the parent view sends new data (assigns) down to this LiveComponent before it renders.

  @impl true
  def update(assigns, socket) do
    {:ok,
      socket
      |> assign(assigns)
      |> assign_new(:delivery_mode, fn -> :delivery end)
      |> assign_new(:saved_addresses, fn -> [] end)
      |> assign_new(:sidebar_open, fn -> false end)
      |> assign_new(:show_cart, fn -> false end)
      |> assign_new(:show_address_modal, fn -> false end)
      |> assign_new(:show_schedule_modal, fn -> false end)
      |> assign_new(:phone_error, fn -> false end)
    # ... keep your other assign_new lines here ...
    # ... SIGN IN/ AUTH  ...
      |> assign_new(:auth_stage, fn -> :entry end)
      |> assign_new(:auth_mode, fn -> :phone end)
      |> assign_new(:phone, fn -> "" end)
      |> assign_new(:email, fn -> "" end)
      |> assign_new(:message, fn -> nil end)
      |> assign_new(:trigger_submit, fn -> false end)
      |> assign_new(:pending_login_token, fn -> nil end)
    }
  end


  @impl true
  def handle_event("open_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: true, address_query: "", address_suggestions: [])}
  end

  @impl true
  def handle_event("close_address_modal", _, socket) do
    {:noreply, assign(socket, show_address_modal: false, address_suggestions: [])}
  end

  @impl true
  def handle_event("clear_query", _, socket) do
    {:noreply, assign(socket, address_query: "", address_suggestions: [])}
  end

  @impl true
  def handle_event("search_address", %{"value" => query}, socket) do
    suggestions =
      if String.length(query) > 1 do
        [
          "#{query} - Washington, DC, USA",
          "#{query} Avenue, Washington, DC",
          "#{query} Street NW, Washington, DC"
        ]
      else
        []
      end

    {:noreply, assign(socket, address_query: query, address_suggestions: suggestions)}
  end

  # @impl true
  # def handle_event("select_address", %{"address" => address}, socket) do
  #   {:noreply, assign(socket, current_address: address, show_address_modal: false, address_query: "", address_suggestions: [])}
  # end

  # @impl true
  # def handle_event("select_address", %{"address" => address}, socket) do
  #   # Notify the parent LiveView to handle the database write and global sync
  #   send(self(), {:update_select_address, address})
  #   {:noreply, assign(socket, show_address_modal: false, address_query: "", address_suggestions: [])}
  # end


  @impl true
  def handle_event("update_select_address", %{"address" => address}, socket) do
    send(self(), {:update_select_address, address})
    {:noreply, assign(socket, show_address_modal: false, address_query: "", address_suggestions: [])}
  end

  @impl true
  def handle_event("select_saved_address", %{"address" => address}, socket) do
    {:noreply, assign(socket, current_address: address, show_address_modal: false, address_query: "", address_suggestions: [])}
  end
end
