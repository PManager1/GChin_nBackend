defmodule UdoWeb.MerchantSetupComponent do
  @moduledoc """
  The setup box on /merchant, the first time after a claim (/owner or /claimstore). Its own file
  because merchant_live.ex is already over 800 lines; only /merchant uses it.

  Step 1, confirm your phone: a text code to the claim's phone logs them in (the same login as
  UdoWeb.SigninModal: the token is posted to /session, which comes back here with `return_to`).
  The number can be fixed only before the first text (Udo.Leads.change_claim_phone/2). Signed in
  with another phone: they can switch accounts.
  Step 2, code and terms: their code (short, suggested from the restaurant's name) and the
  merchant terms. The address from /owner or /claimstore is shown, not asked again; only an
  older claim without one gets the street box (Google suggestions) and, if needed, the zip. Finish makes the
  brand (Udo.Brands.create_owner_brand/3) and tells the page (`:setup_done`).
  """
  use UdoWeb, :live_component

  alias Udo.{Brands, Geocoding, Leads, Referrals}

  @impl true
  def update(assigns, socket) do
    # The box keeps its own copy of the claim (code sent, phone changed); the page's copy is older.
    socket = socket |> assign(Map.delete(assigns, :lead)) |> assign_new(:lead, fn -> assigns.lead end)
    lead = socket.assigns.lead
    user = assigns.current_user

    step =
      cond do
        is_nil(user) -> if lead.data["code_sent_at"], do: :otp, else: :phone
        Leads.phone_digits(user.phone) == lead.phone -> :store
        true -> :other
      end

    {:ok,
     socket
     |> assign_new(:error, fn -> nil end)
     |> assign_new(:notice, fn -> nil end)
     |> assign_new(:editing_phone, fn -> false end)
     |> assign_new(:trigger_submit, fn -> false end)
     |> assign_new(:login_token, fn -> nil end)
     |> assign_new(:addr_suggestions, fn -> [] end)
     |> assign_new(:places_session, fn -> Ecto.UUID.generate() end)
     |> assign_new(:place, fn -> nil end)
     |> assign_new(:suggestions, fn -> Referrals.suggest_codes(lead.data["restaurant"]) end)
     |> assign_new(:code_msg, fn -> nil end)
     |> assign_new(:step, fn -> step end)
     |> assign_new(:form, fn -> store_form(lead, user, socket) end)}
  end

  # Step 2 starts with what the claim already has: the street from /claimstore's address box.
  defp store_form(lead, user, socket) do
    suggested = List.first(socket.assigns[:suggestions] || Referrals.suggest_codes(lead.data["restaurant"]))

    %{
      "street" => lead.data["street"] || street_of(lead.data["address"]),
      "suite" => lead.data["suite"] || "",
      "zip" => lead.data["zip"] || "",
      "code" => suggested || (user && user.referral_code) || "",
      "terms" => "false"
    }
  end

  # "412 H St NE, Washington, DC 20002, USA" → "412 H St NE".
  defp street_of(nil), do: ""
  defp street_of(address), do: address |> String.split(",") |> List.first() |> String.trim()

  # ---- Step 1: phone ----

  @impl true
  def handle_event("edit_phone", _params, socket) do
    if socket.assigns.lead.data["code_sent_at"],
      do: {:noreply, assign(socket, error: "We already texted that number. Call Jay to change it.")},
      else: {:noreply, assign(socket, editing_phone: true, error: nil)}
  end

  def handle_event("save_phone", %{"phone" => phone}, socket) do
    case Leads.change_claim_phone(socket.assigns.lead, phone) do
      {:ok, lead} -> {:noreply, assign(socket, lead: lead, editing_phone: false, error: nil)}
      {:error, :invalid, message} -> {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("send_code", _params, socket), do: {:noreply, send_code(socket, nil)}

  def handle_event("resend_code", _params, socket), do: {:noreply, send_code(socket, "New code sent.")}

  def handle_event("verify_code", %{"otp" => code}, socket) do
    case Udo.Auth.verify_otp(:phone, socket.assigns.lead.phone, String.trim(code)) do
      {:ok, login_token} ->
        # From now on only this phone's account can use the ?claim= link (MerchantLive.setup_claim/2).
        Leads.update_claim(socket.assigns.lead, %{"phone_verified_at" => :now})
        {:noreply, assign(socket, trigger_submit: true, login_token: login_token, error: nil)}

      {:error, :rate_limited} ->
        {:noreply, assign(socket, error: "Too many attempts. Please request a new code.", notice: nil)}

      {:error, :expired} ->
        {:noreply, assign(socket, error: "That code expired. Please request a new one.", notice: nil)}

      {:error, _} ->
        {:noreply, assign(socket, error: "That code didn't match. Try again.", notice: nil)}
    end
  end

  # ---- Step 2: store and code ----

  # Any typing keeps the values. Typing in the street box asks Google for suggestions (3+
  # letters) and drops an earlier pick; typing a code checks it.
  def handle_event("store_change", %{"store" => params} = all, socket) do
    form = Map.merge(socket.assigns.form, params)
    socket = assign(socket, form: form)

    case all["_target"] do
      ["store", "street"] ->
        q = String.trim(form["street"] || "")
        suggestions = if String.length(q) >= 3, do: Geocoding.autocomplete(q, socket.assigns.places_session), else: []
        {:noreply, assign(socket, addr_suggestions: suggestions, place: nil)}

      ["store", "code"] ->
        {:noreply, assign(socket, code_msg: code_problem(form["code"], socket.assigns.current_user))}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("addr_pick", %{"place_id" => place_id, "label" => label}, socket) do
    place =
      case Geocoding.place_details(place_id, socket.assigns.places_session) do
        {:ok, place} -> place
        _ -> nil
      end

    form = Map.put(socket.assigns.form, "street", street_of(label))
    form = if place && place.zip && form["zip"] == "", do: Map.put(form, "zip", place.zip), else: form

    {:noreply,
     assign(socket, form: form, place: place, addr_suggestions: [], places_session: Ecto.UUID.generate())}
  end

  def handle_event("addr_close", _params, socket), do: {:noreply, assign(socket, addr_suggestions: [])}

  def handle_event("pick_code", %{"code" => code}, socket) do
    {:noreply,
     assign(socket,
       form: Map.put(socket.assigns.form, "code", code),
       code_msg: code_problem(code, socket.assigns.current_user)
     )}
  end

  def handle_event("finish", %{"store" => params}, socket) do
    form = Map.merge(socket.assigns.form, params)
    place = socket.assigns.place || %{}

    attrs =
      Map.merge(form, %{
        "lat" => place[:lat],
        "lng" => place[:lng],
        "city" => place[:city]
      })

    with nil <- code_problem(form["code"], socket.assigns.current_user),
         {:ok, _brand} <- Brands.create_owner_brand(socket.assigns.current_user, socket.assigns.lead, attrs) do
      send(self(), :setup_done)
      {:noreply, socket}
    else
      message when is_binary(message) -> {:noreply, assign(socket, form: form, code_msg: message)}
      {:error, :invalid, message} -> {:noreply, assign(socket, form: form, error: message)}
    end
  end

  defp send_code(socket, notice) do
    lead = socket.assigns.lead

    case Udo.Auth.send_otp(:phone, lead.phone) do
      {:ok, :sent} ->
        {:ok, lead} = Leads.update_claim(lead, %{"code_sent_at" => lead.data["code_sent_at"] || :now})
        socket = assign(socket, lead: lead, step: :otp, error: nil, notice: notice, editing_phone: false)
        if notice, do: push_event(socket, "otp-reset", %{}), else: socket

      {:error, :rate_limited} ->
        assign(socket, error: "Please wait a minute before asking for another code.", notice: nil)

      {:error, _} ->
        assign(socket, error: "Couldn't send the code. Check the number, or call Jay.", notice: nil)
    end
  end

  # The same rules as everywhere else (Udo.Referrals.validate_code/1), plus free. Their own
  # current code is fine.
  defp code_problem(code, user) do
    case Referrals.validate_code(to_string(code)) do
      {:ok, code} ->
        if Referrals.taken?(code) and not (user && code in [user.referral_code, user.previous_code]),
          do: Referrals.error_message(:taken)

      {:error, rule} ->
        Referrals.error_message(rule)
    end
  end

  # Claims from /owner and /claimstore have the street. Only older claims are asked for it here.
  defp known_address?(lead), do: (lead.data["street"] || lead.data["address"]) not in [nil, ""]

  defp masked(phone), do: "…-" <> String.slice(to_string(phone), -4, 4)

  @impl true
  def render(assigns) do
    assigns = assign(assigns, return_to: "/merchant?" <> URI.encode_query(%{claim: assigns.token}))

    ~H"""
    <div id={@id} class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 px-4">
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="setupTitle"
        class="w-full max-w-md max-h-[92vh] overflow-y-auto rounded-2xl bg-o-surface text-o-ink border border-o-line p-6 sm:p-7 flex flex-col gap-5 shadow-xl"
      >
        <%!-- Login hand-off, like UdoWeb.SigninModal: /session logs in and comes back here. --%>
        <form id="setup-login" action={~p"/session"} method="post" phx-trigger-action={@trigger_submit} class="hidden">
          <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
          <input type="hidden" name="login_token" value={@login_token} />
          <input type="hidden" name="return_to" value={@return_to} />
        </form>

        <div>
          <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink">
            Step {if @step == :store, do: 2, else: 1} of 2
          </p>
          <h2 id="setupTitle" class="font-o-display font-bold text-2xl tracking-tight mt-2">
            {if @step == :store, do: "Your code", else: "Hi #{first_name(@lead.name)}, let's set up #{@lead.data["restaurant"]}"}
          </h2>
        </div>

        <p :if={@error} id="setupError" role="alert" class="text-sm font-semibold text-o-hot">{@error}</p>
        <p :if={@notice} class="text-sm font-semibold text-o-accentink">{@notice}</p>

        <%!-- Step 1: confirm the phone --%>
        <div :if={@step == :phone} id="setupPhone" class="flex flex-col gap-4">
          <p class="text-o-muted">We'll text a code to your phone. That's how you log in to your store, now and next time.</p>
          <div :if={!@editing_phone} class="rounded-xl bg-o-bg border border-o-line px-4 py-3 flex items-center justify-between gap-3">
            <span id="setupPhoneNumber" class="font-o-mono text-lg">{Leads.format_phone(@lead.phone)}</span>
            <button type="button" id="editPhone" phx-click="edit_phone" phx-target={@myself} class="text-sm font-semibold text-o-muted underline underline-offset-4">Wrong number? Change it</button>
          </div>
          <form :if={@editing_phone} id="phoneForm" phx-submit="save_phone" phx-target={@myself} class="flex gap-2">
            <label for="setupNewPhone" class="sr-only">Mobile number</label>
            <input id="setupNewPhone" name="phone" type="tel" data-phone required autocomplete="tel" placeholder="202-555-0147" class="min-w-0 flex-1 rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
            <button class="rounded-full bg-o-accent text-o-accentfg px-5 font-semibold">Save</button>
          </form>
          <button :if={!@editing_phone} type="button" id="sendCode" phx-click="send_code" phx-target={@myself} phx-disable-with="Sending…" class="rounded-full bg-o-accent text-o-accentfg py-3 font-semibold">Text me a code</button>
        </div>

        <div :if={@step == :otp} id="setupOtp" class="flex flex-col gap-4">
          <p class="text-o-muted">We texted a 6-digit code to {Leads.format_phone(@lead.phone)}.</p>
          <form id="otpForm" phx-submit="verify_code" phx-target={@myself} class="flex flex-col gap-3">
            <label for="setupOtpInput" class="text-sm font-semibold">Code</label>
            <input id="setupOtpInput" name="otp" inputmode="numeric" autocomplete="one-time-code" maxlength="6" required class="rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono text-xl tracking-[0.3em]" />
            <button class="rounded-full bg-o-accent text-o-accentfg py-3 font-semibold" phx-disable-with="Checking…">Log in</button>
          </form>
          <button type="button" phx-click="resend_code" phx-target={@myself} class="self-start text-sm font-semibold text-o-muted underline underline-offset-4">Send a new code</button>
        </div>

        <%!-- Signed in with a different phone than the claim's --%>
        <div :if={@step == :other} id="setupOther" class="flex flex-col gap-4">
          <p>You're signed in as <strong class="font-o-mono">{masked(@current_user.phone)}</strong>. This claim is for <strong class="font-o-mono">{masked(@lead.phone)}</strong>.</p>
          <form id="switchAccount" action={~p"/session"} method="post">
            <input type="hidden" name="_method" value="delete" />
            <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
            <input type="hidden" name="return_to" value={@return_to} />
            <button class="w-full rounded-full bg-o-accent text-o-accentfg py-3 font-semibold">Switch account</button>
          </form>
        </div>

        <%!-- Step 2: what's still missing, the code and the terms --%>
        <.form :if={@step == :store} for={%{}} as={:store} id="setupStore" phx-change="store_change" phx-submit="finish" phx-target={@myself} class="flex flex-col gap-4">
          <%!-- The address was given on /owner or /claimstore: shown, not asked again. --%>
          <div :if={known_address?(@lead)} id="setupAddress" class="rounded-xl bg-o-bg border border-o-line px-4 py-3">
            <div class="text-sm font-semibold">{@lead.data["restaurant"]}</div>
            <div class="text-sm text-o-muted">{@form["street"]} · {@form["zip"]}</div>
            <input type="hidden" name="store[street]" value={@form["street"]} />
            <input type="hidden" name="store[suite]" value={@form["suite"]} />
          </div>

          <div :if={!known_address?(@lead)} class="grid grid-cols-[1fr_6rem] gap-3">
            <div class="relative min-w-0">
              <label for="setupStreet" class="text-sm font-semibold">Street address</label>
              <input id="setupStreet" name="store[street]" value={@form["street"]} required maxlength="120" autocomplete="off" phx-debounce="300" placeholder="412 H St NE" role="combobox" aria-autocomplete="list" aria-controls="setupAddrSuggest" aria-expanded={to_string(@addr_suggestions != [])} class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
              <div :if={@addr_suggestions != []} id="setupAddrSuggest" role="listbox" phx-click-away="addr_close" phx-target={@myself} class="absolute z-20 mt-1 w-full overflow-hidden rounded-xl border border-o-line bg-o-surface shadow-lg">
                <button :for={s <- @addr_suggestions} type="button" role="option" phx-click="addr_pick" phx-target={@myself} phx-value-place_id={s.place_id} phx-value-label={s.description} class="block w-full px-4 py-2.5 text-left text-sm hover:bg-o-tint">{s.description}</button>
              </div>
            </div>
            <div>
              <label for="setupSuite" class="text-sm font-semibold">Suite</label>
              <input id="setupSuite" name="store[suite]" value={@form["suite"]} maxlength="30" placeholder="Optional" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5" />
            </div>
          </div>
          <div :if={@lead.data["zip"] in [nil, ""]}>
            <label for="setupZip" class="text-sm font-semibold">Zip code</label>
            <input id="setupZip" name="store[zip]" value={@form["zip"]} inputmode="numeric" maxlength="5" required class="mt-1 w-32 rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono" />
          </div>

          <div>
            <label for="setupCode" class="text-sm font-semibold">Your referral code</label>
            <input id="setupCode" name="store[code]" value={@form["code"]} required maxlength="30" autocomplete="off" phx-debounce="300" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono uppercase tracking-[0.12em]" />
            <div :if={@suggestions != []} class="mt-2 flex flex-wrap gap-2">
              <button :for={c <- @suggestions} type="button" phx-click="pick_code" phx-value-code={c} phx-target={@myself} class="rounded-full border border-o-line px-3 py-1 font-o-mono text-xs hover:border-o-accent">{c}</button>
            </div>
            <p :if={@code_msg} id="setupCodeMsg" role="alert" class="mt-1 text-sm text-o-hot">{@code_msg}</p>
            <p class="mt-1 text-xs text-o-muted">This goes on your printed cards. Jay confirms it when he approves you.</p>
          </div>

          <label class="flex items-start gap-3 text-sm">
            <input type="hidden" name="store[terms]" value="false" />
            <input id="setupTerms" type="checkbox" name="store[terms]" value="true" checked={@form["terms"] == "true"} class="mt-1 w-4 h-4" style="accent-color: var(--accent)" />
            <span>
              I agree to the
              <a href={~p"/merchant-terms"} target="_blank" class="font-semibold text-o-accentink underline">merchant terms</a>
              and confirm I'm authorized to act for this business.
            </span>
          </label>

          <button class="rounded-full bg-o-accent text-o-accentfg py-3 font-semibold" phx-disable-with="Saving…">Finish setup</button>
        </.form>
      </div>
    </div>
    """
  end

  defp first_name(name), do: name |> to_string() |> String.split() |> List.first() || ""
end
