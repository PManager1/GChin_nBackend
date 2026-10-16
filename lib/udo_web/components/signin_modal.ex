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
                <.form for={%{}} phx-submit="send_code" phx-target={@myself}>
                  <div class="space-y-1">
                    <label class="block text-sm font-medium text-gray-700">Phone Number</label>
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
        {:noreply, assign(socket, message: "Please wait a moment before requesting another code.")}
      {:error, _reason} ->
        {:noreply, assign(socket, message: "Couldn't send code. Check the number and try again.")}
    end
  end

  def handle_event("send_code", %{"email" => email}, socket) do
    case Udo.Auth.send_otp(:email, email) do
      {:ok, :sent} ->
        {:noreply, assign(socket, email: email, auth_stage: :otp, message: nil, notice: nil)}
      {:error, :rate_limited} ->
        {:noreply, assign(socket, message: "Please wait a moment before requesting another code.")}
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
        {:noreply, assign(socket, message: "Please wait a moment before requesting another code.", notice: nil)}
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
