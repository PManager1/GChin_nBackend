defmodule UdoWeb.SigninModal do
  use UdoWeb, :live_component

  @impl true
  @spec update((any() -> any()) | maybe_improper_list() | map(), any()) :: {:ok, map()}
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:auth_stage, fn -> :entry end)
     |> assign_new(:auth_mode, fn -> :phone end)
     |> assign_new(:phone, fn -> "" end)
     |> assign_new(:email, fn -> "" end)
     |> assign_new(:message, fn -> nil end)
     |> assign_new(:notice, fn -> nil end)
     |> assign_new(:phone_error, fn -> false end)
     |> assign_new(:trigger_submit, fn -> false end)
     |> assign_new(:pending_login_token, fn -> nil end)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <%= if @open do %>
        <div class="fixed inset-0 z-[100] flex items-center justify-center p-4">
          <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>
          <div class="relative w-full max-w-md bg-white rounded-2xl shadow-xl p-6 md:p-10 overflow-y-auto max-h-[90dvh]">

            <form id="login-form" action={~p"/session"} method="post" phx-trigger-action={@trigger_submit}>
              <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
              <input type="hidden" name="login_token" value={@pending_login_token} />
              <input type="hidden" name="method" value="phone" />
              <%!-- Filled in by the LoginMethods hook: come back to the page they were on. --%>
              <input type="hidden" name="return_to" value="/" data-return-to />
            </form>

            <%= if @message do %>
              <div class="mb-4 px-4 py-3 bg-red-50 border border-red-200 rounded-xl text-sm font-semibold text-red-600 text-center">
                {@message}
              </div>
            <% end %>

            <%= if @notice do %>
              <div class="mb-4 px-4 py-3 bg-green-50 border border-green-200 rounded-xl text-sm font-semibold text-green-700 text-center">
                {@notice}
              </div>
            <% end %>

            <button type="button" phx-click="close" phx-target={@myself} class="absolute top-4 right-4 w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition z-10 cursor-pointer" aria-label="Close">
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
                <div id="signin-methods" phx-hook="LoginMethods">
                <.form for={%{}} phx-submit="send_code" phx-target={@myself}>
                  <div class="space-y-1">
                    <label class="flex items-center justify-between text-sm font-medium text-gray-700">
                      Phone Number <.last_used method="phone" />
                    </label>
                    <input
                      type="tel"
                      name="phone"
                      id="phone-input"
                      data-phone
                      phx-hook="PhoneMask"
                      autocomplete="tel"
                      placeholder="202-555-0147"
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

                <.social_buttons />

                <div class="mt-4 text-center">
                  <button type="button" phx-click="switch_mode" phx-value-mode="email" phx-target={@myself} class="inline-flex items-center gap-2 text-orange-500 hover:text-orange-600 font-semibold text-sm transition cursor-pointer">
                    <.icon name="hero-envelope" class="size-4" />
                    Lost your phone? Send login code to your email
                  </button>
                </div>

                <details class="mt-3 text-center text-sm text-gray-600">
                  <summary class="cursor-pointer font-medium text-gray-500 hover:text-gray-700">Can't find your account?</summary>
                  <p class="mt-2">Try logging in with your phone number. If you've ordered before, it opens your account.</p>
                </details>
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
                <%!-- phx-update="ignore" keeps typed digits + button state across re-renders (e.g. error banner) --%>
                <div id="signin-otp" phx-hook="OtpInput" phx-update="ignore">
                <input type="hidden" name="otp" value="" />
                <div class="flex gap-1.5 sm:gap-2 justify-center my-5">
                  <%= for i <- 0..5 do %>
                    <input
                      type="text"
                      inputmode="numeric"
                      maxlength="6"
                      data-otp-box={i}
                      autocomplete={if i == 0, do: "one-time-code", else: "off"}
                      aria-label={"Digit #{i + 1}"}
                      class="w-10 h-12 sm:w-12 sm:h-14 text-center text-2xl font-bold border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500 focus:border-transparent transition"
                    />
                  <% end %>
                </div>

                <button id="signin-otp-submit" type="submit" disabled class="w-full bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3.5 px-6 rounded-lg text-base transition duration-300 shadow-md cursor-pointer disabled:bg-gray-300 disabled:cursor-not-allowed">
                  Verify & Login
                </button>
                </div>
              </.form>

              <div class="flex items-center justify-end mt-3 text-sm">
                <button type="button" phx-click="resend_code" phx-target={@myself} class="text-orange-500 hover:text-orange-600 font-semibold transition cursor-pointer">Resend code</button>
              </div>
            <% end %>

            <div class="mt-6 text-center">
              <p class="text-gray-500 text-sm leading-relaxed">By providing your details, you agree to receive a one-time verification message from {Udo.SiteVariables.company_name()}. Message and data rates may apply. View our <a href="/legal/privacy-policy" class="text-blue-600 font-medium hover:text-blue-800 transition">Privacy Policy</a>.</p>
            </div>

            <%= if @auth_stage == :entry do %>
              <p class="text-center text-gray-600 mt-4 text-sm">
                Don't have an account?
                <button type="button" phx-click="switch_to_signup" phx-target={@myself} class="text-orange-500 font-semibold hover:underline cursor-pointer">Sign up</button>
              </p>
            <% end %>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  @doc """
  "or" line + Continue with Apple / Google. One link per provider to the browser flow
  (UdoWeb.SessionController.oauth_start/2); the same button signs up and signs in.
  The LoginMethods hook adds `return_to` and shows the "Last used" label.
  Hidden while the /admin switch is off.
  """
  def social_buttons(assigns) do
    ~H"""
    <div :if={Udo.Auth.social_enabled?()}>
      <div class="mt-6 flex items-center gap-3">
        <div class="flex-1 h-px bg-gray-200"></div>
        <span class="text-gray-400 text-sm font-medium">or</span>
        <div class="flex-1 h-px bg-gray-200"></div>
      </div>

      <div class="mt-4 space-y-3">
        <a
          href={~p"/auth/oauth/apple"}
          data-oauth-link
          class="relative flex w-full items-center justify-center gap-2 rounded-lg bg-black py-3 px-6 text-base font-semibold text-white transition hover:bg-gray-900"
        >
          <svg class="h-5 w-5" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M16.37 12.62c-.02-2.2 1.8-3.26 1.88-3.31-1.03-1.5-2.62-1.7-3.18-1.73-1.35-.14-2.64.8-3.33.8-.69 0-1.74-.78-2.87-.76-1.47.02-2.83.86-3.59 2.18-1.54 2.66-.39 6.6 1.1 8.76.73 1.06 1.6 2.24 2.73 2.2 1.1-.05 1.51-.71 2.84-.71 1.32 0 1.7.71 2.86.69 1.18-.02 1.93-1.07 2.65-2.13.84-1.22 1.18-2.41 1.2-2.47-.03-.01-2.3-.88-2.32-3.5zM14.2 6.17c.6-.73 1.01-1.75.9-2.76-.87.04-1.92.58-2.54 1.31-.56.65-1.05 1.69-.92 2.68.97.08 1.96-.49 2.56-1.23z"/></svg>
          Continue with Apple
          <.last_used method="apple" class="absolute right-3" />
        </a>

        <a
          href={~p"/auth/oauth/google"}
          data-oauth-link
          class="relative flex w-full items-center justify-center gap-2 rounded-lg border border-gray-300 bg-white py-3 px-6 text-base font-semibold text-gray-800 transition hover:bg-gray-50"
        >
          <svg class="h-5 w-5" viewBox="0 0 48 48" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/><path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/><path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/><path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/></svg>
          Continue with Google
          <.last_used method="google" class="absolute right-3" />
        </a>
      </div>
    </div>
    """
  end

  attr :method, :string, required: true
  attr :class, :string, default: nil

  # Hidden until the LoginMethods hook finds this method in localStorage.
  defp last_used(assigns) do
    ~H"""
    <span data-last-used={@method} class={["hidden rounded-full bg-orange-100 px-2 py-0.5 text-[11px] font-bold text-orange-700", @class]}>
      Last used
    </span>
    """
  end

  @impl true
  def handle_event("close", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_signin_modal: false)
    {:noreply, assign(socket, auth_stage: :entry, message: nil, notice: nil)}
  end

  def handle_event("switch_to_signup", _params, socket) do
    send_update(UdoWeb.HeaderComponent,
      id: "global-header",
      show_signin_modal: false,
      show_signup_modal: true
    )

    {:noreply, assign(socket, auth_stage: :entry, message: nil, notice: nil)}
  end

  def handle_event("send_code", %{"phone" => phone}, socket) do
    case Udo.Auth.send_otp(:phone, phone) do
      {:ok, :sent} ->
        {:noreply, assign(socket, phone: phone, auth_stage: :otp, message: nil, notice: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Too many codes. Please try again in an hour.")}
      {:error, :unsupported_phone} ->
        {:noreply, assign(socket, message: "Please use a US phone number.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Couldn't send code. Check the number and try again.")}
    end
  end

  def handle_event("send_code", %{"email" => email}, socket) do
    case Udo.Auth.send_otp(:email, email) do
      {:ok, :sent} ->
        {:noreply, assign(socket, email: email, auth_stage: :otp, message: nil, notice: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Too many codes. Please try again in an hour.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Couldn't send code. Check the address and try again.")}
    end
  end

  def handle_event("resend_code", _params, socket) do
    %{auth_mode: mode, phone: phone, email: email} = socket.assigns
    identifier = if mode == :phone, do: phone, else: email

    case Udo.Auth.send_otp(mode, identifier) do
      {:ok, :sent} ->
        {:noreply,
         socket
         |> assign(message: nil, notice: "New code sent!")
         |> push_event("otp-reset", %{})}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Too many codes. Please try again in an hour.", notice: nil)}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Failed to resend. Try again.", notice: nil)}
    end
  end

  def handle_event("verify_otp", %{"otp" => code}, socket) do
    socket = assign(socket, notice: nil)
    identifier = if socket.assigns.auth_mode == :phone, do: socket.assigns.phone, else: socket.assigns.email

    case Udo.Auth.verify_otp(socket.assigns.auth_mode, identifier, code) do
      {:ok, login_token} ->
        {:noreply, assign(socket, trigger_submit: true, pending_login_token: login_token, message: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Too many attempts. Please request a new code.")}
      {:error, :too_many_attempts} ->
        {:noreply, assign(socket, message: "Too many wrong codes. Please try again in an hour.")}
      {:error, :expired} ->
        {:noreply, assign(socket, message: "That code expired. Please request a new one.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "That code didn't match. Try again.")}
    end
  end

  def handle_event("switch_mode", %{"mode" => mode_str}, socket) do
    case parse_mode(mode_str) do
      {:ok, mode} -> {:noreply, assign(socket, auth_mode: mode, message: nil, notice: nil)}
      {:error, _} -> {:noreply, socket}
    end
  end

  def handle_event("set_stage", %{"stage" => stage_str}, socket) do
    case parse_stage(stage_str) do
      {:ok, stage} -> {:noreply, assign(socket, auth_stage: stage, message: nil, notice: nil)}
      {:error, _} -> {:noreply, socket}
    end
  end

  defp parse_mode("phone"), do: {:ok, :phone}
  defp parse_mode("email"), do: {:ok, :email}
  defp parse_mode(_), do: {:error, :invalid}

  defp parse_stage("entry"), do: {:ok, :entry}
  defp parse_stage("otp"), do: {:ok, :otp}
  defp parse_stage(_), do: {:error, :invalid}
end
