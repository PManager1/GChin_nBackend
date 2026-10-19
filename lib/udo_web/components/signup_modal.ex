defmodule UdoWeb.SignupModal do
  use UdoWeb, :live_component

  @impl true
  @spec update((any() -> any()) | maybe_improper_list() | map(), any()) :: {:ok, map()}
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:auth_stage, fn -> :entry end)
     |> assign_new(:full_name, fn -> "" end)
     |> assign_new(:phone, fn -> "" end)
     |> assign_new(:name_error, fn -> false end)
     |> assign_new(:phone_error, fn -> false end)
     |> assign_new(:message, fn -> nil end)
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

            <form id="signup-login-form" action={~p"/session"} method="post" phx-trigger-action={@trigger_submit}>
              <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
              <input type="hidden" name="login_token" value={@pending_login_token} />
              <input type="hidden" name="method" value="phone" />
              <input type="hidden" name="return_to" value="/" data-return-to />
            </form>

            <button type="button" phx-click="close" phx-target={@myself} class="absolute top-4 right-4 w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition z-10 cursor-pointer" aria-label="Close">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" /></svg>
            </button>

            <%= if @auth_stage == :otp do %>
              <button type="button" phx-click="set_stage" phx-value-stage="entry" phx-target={@myself} class="absolute top-4 left-4 w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-700 transition z-10 cursor-pointer" aria-label="Back">
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7" /></svg>
              </button>
            <% end %>

            <div class="text-center mb-8 mt-2">
              <h1 class="text-4xl font-bold mb-2"><span class="text-orange-500">U-</span><span class="text-black">DO</span></h1>
              <%= if @auth_stage == :otp do %>
                <h2 class="text-xl font-semibold text-gray-900">Verify your phone</h2>
                <p class="text-gray-600 mt-2">Enter the 6-digit code we sent you</p>
              <% else %>
                <h2 class="text-xl font-semibold text-gray-900">You're just a few steps away from getting started</h2>
                <p class="text-gray-600 mt-2">Verify your number to continue with {Udo.SiteVariables.company_name()}</p>
              <% end %>
            </div>

            <%= if @message do %>
              <div class="mb-4 p-4 rounded-xl text-sm font-medium bg-red-50 text-red-600 border border-red-200">
                {@message}
              </div>
            <% end %>

            <%= if @auth_stage == :entry do %>
              <div id="signup-methods" phx-hook="LoginMethods">
              <.form for={%{}} phx-submit="send_code" phx-target={@myself} class="space-y-4">
                <div>
                  <label for="signupFullName" class="block text-sm font-medium text-gray-700 mb-2">Full Name</label>
                  <input
                    type="text"
                    id="signupFullName"
                    name="full_name"
                    value={@full_name}
                    required
                    placeholder="Jane Smith"
                    class={"w-full px-4 py-3 border rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500 focus:border-transparent transition " <> if(@name_error, do: "border-red-500", else: "border-gray-300")}
                  />
                  <%= if @name_error do %>
                    <p class="text-red-500 text-sm mt-1">Please enter your name</p>
                  <% end %>
                </div>

                <div>
                  <label for="signupPhone" class="block text-sm font-medium text-gray-700 mb-2">Phone Number</label>
                  <input
                    type="tel"
                    id="signupPhone"
                    name="phone"
                    value={@phone}
                    data-phone
                    phx-hook="PhoneMask"
                    required
                    placeholder="202-555-0147"
                    class={"w-full px-4 py-3 border rounded-lg focus:outline-none focus:ring-2 focus:ring-orange-500 focus:border-transparent transition " <> if(@phone_error, do: "border-red-500", else: "border-gray-300")}
                  />
                  <%= if @phone_error do %>
                    <p class="text-red-500 text-sm mt-1">Phone number must be exactly 10 digits.</p>
                  <% end %>
                </div>

                <div class="space-y-3 text-gray-500">
                  <p class="text-xs">Message and data rates may apply</p>
                  <p class="text-sm">You can unsubscribe at any time</p>
                  <p class="flex items-center gap-1 text-sm">
                    <svg class="w-5 h-5 text-green-600" fill="currentColor" viewBox="0 0 20 20"><path fill-rule="evenodd" d="M2.166 4.999A11.954 11.954 0 0010 1.944 11.954 11.954 0 0017.834 5c.11.65.166 1.32.166 2.001 0 5.225-3.34 9.67-8 11.317C5.34 16.67 2 12.225 2 7c0-.682.057-1.35.166-2.001zm11.541 3.708a1 1 0 00-1.414-1.414L9 10.586 7.707 9.293a1 1 0 00-1.414 1.414l2 2a1 1 0 001.414 0l4-4z" clip-rule="evenodd" /></svg>
                    <span>Your information is Secure & protected</span>
                  </p>
                </div>

                <button type="submit" class="w-full bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3.5 px-6 rounded-lg text-lg transition duration-300 shadow-md hover:shadow-lg flex items-center justify-center gap-2 cursor-pointer">
                  Continue
                  <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" /></svg>
                </button>

                <p class="text-center text-sm text-gray-600">You'll stay signed in for faster access</p>
                <p class="text-xs text-gray-500 text-center leading-relaxed">
                  By continuing, I agree to the <a href="/terms/" class="text-orange-500 hover:underline">User Terms</a>, <a href="/legal/privacy-policy" class="text-orange-500 hover:underline">Privacy Policy</a> and I authorize {Udo.SiteVariables.company_name()} and its partner technology companies to send me text notifications.
                </p>
              </.form>

              <UdoWeb.SigninModal.social_buttons />
              </div>
            <% else %>
              <div class="text-center mb-1">
                <p class="text-sm text-gray-700">Enter the 6-digit code we sent to</p>
                <p class="text-xs font-semibold text-gray-900 mt-0.5">{@phone}</p>
              </div>

              <.form for={%{}} phx-submit="verify_otp" phx-target={@myself}>
                <div class="flex gap-2 justify-center my-5">
                  <input type="text" name="otp" maxlength="6" placeholder="123456" class="w-full text-center text-2xl tracking-widest font-bold border border-gray-300 rounded-lg py-3 focus:outline-none focus:ring-2 focus:ring-orange-500" />
                </div>

                <button type="submit" class="w-full bg-orange-500 hover:bg-orange-600 text-white font-semibold py-3.5 px-6 rounded-lg text-base transition duration-300 shadow-md cursor-pointer">
                  Verify & Create Account
                </button>
              </.form>

              <div class="flex items-center justify-end mt-3 text-sm">
                <button type="button" phx-click="resend_code" phx-target={@myself} class="text-orange-500 hover:text-orange-600 font-semibold transition cursor-pointer">Resend code</button>
              </div>
            <% end %>

            <p class="text-center text-gray-600 mt-6">
              Already have an account?
              <button type="button" phx-click="switch_to_signin" phx-target={@myself} class="text-orange-500 font-semibold hover:underline cursor-pointer">Sign in</button>
            </p>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  @impl true
  def handle_event("close", _params, socket) do
    send_update(UdoWeb.HeaderComponent, id: "global-header", show_signup_modal: false)
    {:noreply, assign(socket, auth_stage: :entry, message: nil)}
  end

  def handle_event("switch_to_signin", _params, socket) do
    send_update(UdoWeb.HeaderComponent,
      id: "global-header",
      show_signup_modal: false,
      show_signin_modal: true
    )

    {:noreply, assign(socket, auth_stage: :entry, message: nil)}
  end

  def handle_event("send_code", %{"full_name" => full_name, "phone" => phone}, socket) do
    name_valid = String.trim(full_name) |> String.length() >= 2
    digits = String.replace(phone, ~r/\D/, "")
    phone_valid = String.length(digits) == 10

    cond do
      not name_valid ->
        {:noreply, assign(socket, name_error: true, message: nil)}

      not phone_valid ->
        {:noreply, assign(socket, name_error: false, phone_error: true, message: nil)}

      true ->
        case Udo.Auth.send_otp(:phone, phone) do
          {:ok, :sent} ->
            {:noreply,
             assign(socket,
               full_name: String.trim(full_name),
               phone: phone,
               name_error: false,
               phone_error: false,
               auth_stage: :otp,
               message: nil
             )}

          {:error, reason} ->
            {:noreply, assign(socket, name_error: false, phone_error: false, message: send_error(reason))}
        end
    end
  end

  def handle_event("resend_code", _params, socket) do
    case Udo.Auth.send_otp(:phone, socket.assigns.phone) do
      {:ok, :sent} -> {:noreply, assign(socket, message: nil)}
      {:error, reason} -> {:noreply, assign(socket, message: send_error(reason))}
    end
  end

  def handle_event("verify_otp", %{"otp" => code}, socket) do
    case Udo.Auth.verify_otp(:phone, socket.assigns.phone, String.trim(code)) do
      {:ok, login_token} ->
        Udo.Auth.save_signup_name(login_token, socket.assigns.full_name)
        {:noreply, assign(socket, trigger_submit: true, pending_login_token: login_token, message: nil)}

      {:error, :too_many_attempts} ->
        {:noreply, assign(socket, message: "Too many wrong codes. Please try again in an hour.")}

      {:error, _reason} ->
        {:noreply, assign(socket, message: "That code didn't match. Try again.")}
    end
  end

  def handle_event("set_stage", %{"stage" => stage_str}, socket) do
    case parse_stage(stage_str) do
      {:ok, stage} -> {:noreply, assign(socket, auth_stage: stage, message: nil)}
      {:error, _} -> {:noreply, socket}
    end
  end

  defp send_error(:rate_limited), do: "Too many codes. Please try again in an hour."
  defp send_error(:unsupported_phone), do: "Please use a US phone number."
  defp send_error(_), do: "Couldn't send code. Check the number and try again."

  defp parse_stage("entry"), do: {:ok, :entry}
  defp parse_stage("otp"), do: {:ok, :otp}
  defp parse_stage(_), do: {:error, :invalid}
end
