defmodule UdoWeb.PaymentModal do
  use UdoWeb, :live_component

  # Klarna and EBT were commented out in the source Svelte component's
  # OPTIONS list, so they're left out of the active list here too — the
  # formatting/label helpers below would need a couple more clauses if you
  # turn them back on.
  @payment_options [
    %{id: "card", label: "Debit / Credit Card", icon: "💳", hint: "Visa, Mastercard, Amex, Discover"},
    %{id: "venmo", label: "Venmo", icon: "💙", hint: "Pay with your Venmo balance"},
    %{id: "paypal", label: "PayPal", icon: "🅿️", hint: "Pay with your PayPal account"},
    %{id: "cashapp", label: "Cash App", icon: "💵", hint: "Pay with your Cash App balance"}
  ]

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if just_opened?(socket) do
        assign(socket,
          stage: "list",
          card_number: "",
          expiry: "",
          cvc: "",
          venmo: "",
          email: "",
          cashtag: "",
          options: @payment_options,
          initialized: true
        )
      else
        socket
        |> assign_new(:stage, fn -> "list" end)
        |> assign_new(:card_number, fn -> "" end)
        |> assign_new(:expiry, fn -> "" end)
        |> assign_new(:cvc, fn -> "" end)
        |> assign_new(:venmo, fn -> "" end)
        |> assign_new(:email, fn -> "" end)
        |> assign_new(:cashtag, fn -> "" end)
        |> assign_new(:options, fn -> @payment_options end)
        |> assign_new(:initialized, fn -> false end)
      end

    {:ok, socket}
  end

  defp just_opened?(socket) do
    Map.get(socket.assigns, :open, false) == true and
      Map.get(socket.assigns, :initialized, false) == false
  end

  # ---------- render ----------

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <%= if @open do %>
        <div class="fixed inset-0 z-[100] flex items-center justify-center p-4" phx-window-keydown="close" phx-key="Escape" phx-target={@myself}>
          <div class="absolute inset-0 bg-black/40 backdrop-blur-sm" phx-click="close" phx-target={@myself}></div>
          <div class="relative w-full max-w-lg bg-white rounded-3xl shadow-2xl overflow-hidden animate-[fadeIn_0.2s_ease-out]">
            <div class="flex items-center justify-between px-6 py-4 border-b border-gray-100">
              <div class="flex items-center gap-2">
                <%= if @stage != "list" do %>
                  <button type="button" phx-click="back_to_list" phx-target={@myself} class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-black transition">
                    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7" /></svg>
                  </button>
                <% end %>
                <h3 class="text-xl font-bold text-gray-900">{title(@stage)}</h3>
              </div>
              <button type="button" phx-click="close" phx-target={@myself} class="w-9 h-9 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-900 transition cursor-pointer">
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" /></svg>
              </button>
            </div>

            <div class="max-h-[70dvh] overflow-y-auto">
              <div class="px-6 py-4">
                <%= if @stage == "list" do %>
                  <div class="space-y-2">
                    <%= for opt <- @options do %>
                      <button type="button" phx-click="go_to_stage" phx-value-stage={opt.id} phx-target={@myself}
                        class="w-full flex items-center justify-between gap-3 px-4 py-3 rounded-xl border border-gray-100 hover:border-gray-200 hover:bg-gray-50 transition">
                        <span class="flex items-center gap-3">
                          <span class="text-xl">{opt.icon}</span>
                          <span class="text-left">
                            <span class="block text-sm font-medium text-black">{opt.label}</span>
                            <span class="block text-xs text-black">{opt.hint}</span>
                          </span>
                        </span>
                        <svg class="w-4 h-4 text-gray-300" fill="none" stroke="currentColor" viewBox="0 0 24 24" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" /></svg>
                      </button>
                    <% end %>
                  </div>
                <% end %>

                <%= if @stage == "card" do %>
                  <form phx-change="update_card_fields" phx-target={@myself} class="space-y-3">
                    <label class="block">
                      <span class="text-xs font-semibold text-black">Card number</span>
                      <input
                        type="text" inputmode="numeric" autocomplete="cc-number" maxlength="19"
                        name="card_number" value={@card_number} placeholder="1234-5678-9012-3456"
                        class="mt-1 w-full border border-gray-300 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#B7410E]/40"
                      />
                    </label>
                    <div class="grid grid-cols-2 gap-3">
                      <label class="block">
                        <span class="text-xs font-semibold text-black">Expiry</span>
                        <input
                          type="text" inputmode="numeric" autocomplete="cc-exp" maxlength="5"
                          name="expiry" value={@expiry} placeholder="MM/YY"
                          class={"mt-1 w-full border rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 " <> if(expiry_error(@expiry) != "", do: "border-red-500 focus:ring-red-400", else: "border-gray-300 focus:ring-[#B7410E]/40")}
                        />
                        <p :if={expiry_error(@expiry) != ""} class="text-xs text-red-500 mt-1">{expiry_error(@expiry)}</p>
                      </label>
                      <label class="block">
                        <span class="text-xs font-semibold text-black">CVC</span>
                        <input
                          type="text" inputmode="numeric" autocomplete="cc-csc" maxlength="3"
                          name="cvc" value={@cvc} placeholder="123"
                          class="mt-1 w-full border border-gray-300 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#B7410E]/40"
                        />
                      </label>
                    </div>
                  </form>
                <% end %>

                <%= if @stage == "venmo" do %>
                  <form phx-change="update_field" phx-target={@myself} class="space-y-3">
                    <label class="block">
                      <span class="text-xs font-semibold text-black">Venmo username or phone</span>
                      <input type="text" name="venmo" value={@venmo} placeholder="@username or (555) 000-0000"
                        class="mt-1 w-full border border-gray-300 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#B7410E]/40" />
                    </label>
                  </form>
                <% end %>

                <%= if @stage == "paypal" do %>
                  <form phx-change="update_field" phx-target={@myself} class="space-y-3">
                    <label class="block">
                      <span class="text-xs font-semibold text-black">PayPal email</span>
                      <input type="email" name="email" value={@email} placeholder="you@example.com"
                        class="mt-1 w-full border border-gray-300 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#B7410E]/40" />
                    </label>
                  </form>
                <% end %>

                <%= if @stage == "cashapp" do %>
                  <form phx-change="update_field" phx-target={@myself} class="space-y-3">
                    <label class="block">
                      <span class="text-xs font-semibold text-black">Cash App $Cashtag</span>
                      <input type="text" name="cashtag" value={@cashtag} placeholder="$username"
                        class="mt-1 w-full border border-gray-300 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#B7410E]/40" />
                    </label>
                  </form>
                <% end %>
              </div>
            </div>

            <%= if @stage != "list" do %>
              <div class="px-6 py-4 border-t border-gray-100 sticky bottom-0 bg-white">
                <button type="button" phx-click="add_method" phx-target={@myself}
                  class="w-full h-12 rounded-xl bg-[#B7410E] hover:bg-[#9A360B] text-white font-semibold text-sm transition">
                  {form_btn_label(@stage)}
                </button>
              </div>
            <% end %>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  # ---------- events ----------

  @impl true
  def handle_event("close", _params, socket) do
    send(self(), :close_payment_modal)
    {:noreply, reset_form(socket)}
  end

  def handle_event("go_to_stage", %{"stage" => stage}, socket) do
    {:noreply, assign(socket, :stage, stage)}
  end

  def handle_event("back_to_list", _params, socket) do
    {:noreply, assign(socket, :stage, "list")}
  end

  def handle_event("update_card_fields", params, socket) do
    {:noreply,
     assign(socket,
       card_number: format_card_number(params["card_number"]),
       expiry: format_expiry(params["expiry"]),
       cvc: format_cvc(params["cvc"])
     )}
  end

  def handle_event("update_field", %{"venmo" => v}, socket), do: {:noreply, assign(socket, :venmo, v)}
  def handle_event("update_field", %{"email" => v}, socket), do: {:noreply, assign(socket, :email, v)}
  def handle_event("update_field", %{"cashtag" => v}, socket), do: {:noreply, assign(socket, :cashtag, v)}

  def handle_event("add_method", _params, socket) do
    label = method_label(socket.assigns.stage, socket.assigns)
    send(self(), {:payment_method_selected, label})
    {:noreply, reset_form(socket)}
  end

  defp reset_form(socket) do
    assign(socket,
      stage: "list",
      card_number: "",
      expiry: "",
      cvc: "",
      venmo: "",
      email: "",
      cashtag: ""
    )
  end

  # ---------- formatting (mirrors the Svelte oninput handlers) ----------

  defp digits_only(nil), do: ""
  defp digits_only(str), do: String.replace(str, ~r/\D/, "")

  defp format_card_number(value) do
    value
    |> digits_only()
    |> String.slice(0, 16)
    |> String.graphemes()
    |> Enum.chunk_every(4)
    |> Enum.map_join("-", &Enum.join/1)
  end

  defp format_expiry(value) do
    digits = value |> digits_only() |> String.slice(0, 4)

    if String.length(digits) > 2 do
      String.slice(digits, 0, 2) <> "/" <> String.slice(digits, 2, 2)
    else
      digits
    end
  end

  defp format_cvc(value) do
    value |> digits_only() |> String.slice(0, 4)
  end

  # ---------- expiry validation (mirrors the Svelte $derived.by) ----------

  defp expiry_error(expiry) when is_nil(expiry) or byte_size(expiry) < 5, do: ""

  defp expiry_error(expiry) do
    with [mm_str, yy_str] <- String.split(expiry, "/"),
         {mm, ""} <- Integer.parse(mm_str),
         {yy, ""} <- Integer.parse(yy_str) do
      cond do
        mm < 1 or mm > 12 -> "Incorrect expiry date"
        card_expired?(mm, yy) -> "Card has expired"
        true -> ""
      end
    else
      _ -> ""
    end
  end

  defp card_expired?(mm, yy) do
    today = Date.utc_today()
    current_year = rem(today.year, 100)
    current_month = today.month
    yy < current_year or (yy == current_year and mm < current_month)
  end

  # ---------- copy helpers ----------

  defp title("list"), do: "Payment method"

  defp title(stage) do
    case Enum.find(@payment_options, &(&1.id == stage)) do
      nil -> "Payment method"
      opt -> opt.label
    end
  end

  defp form_btn_label("card"), do: "Save card"
  defp form_btn_label("venmo"), do: "Connect Venmo"
  defp form_btn_label("paypal"), do: "Connect PayPal"
  defp form_btn_label("cashapp"), do: "Connect Cash App"
  defp form_btn_label(_), do: "Confirm"

  defp method_label("card", assigns) do
    digits = digits_only(assigns.card_number)
    last4 = if digits == "", do: "4242", else: String.slice(digits, -4, 4)
    "Card •••• #{last4}"
  end

  defp method_label("venmo", assigns) do
    value = if String.trim(assigns.venmo || "") == "", do: "@username", else: assigns.venmo
    "Venmo • #{value}"
  end

  defp method_label("paypal", assigns) do
    value = if String.trim(assigns.email || "") == "", do: "user@example.com", else: assigns.email
    "PayPal • #{value}"
  end

  defp method_label("cashapp", assigns) do
    value = if String.trim(assigns.cashtag || "") == "", do: "$username", else: assigns.cashtag
    "Cash App • #{value}"
  end

  defp method_label(_, _), do: "Payment method"
end




# NOTE :
# The Svelte version received `onClose` and `onSelect` as function props from
# its parent. LiveComponents can't take function props, so this uses the same
# message-passing convention as the other modals in this codebase — the
# component sends a message to the LiveView that rendered it, and that
# LiveView's `handle_info` decides what to do:
#
# def handle_info(:close_payment_modal, socket) do
#   {:noreply, assign(socket, :show_payment_modal, false)}
# end
#
# def handle_info({:payment_method_selected, label}, socket) do
#   {:noreply,
#    socket
#    |> assign(:current_payment_method, label)
#    |> assign(:show_payment_modal, false)
#    |> put_flash(:info, "Payment method added!")}
# end
#
# Unlike AddressModal/SigninModal/SignupModal, this one does NOT hardcode a
# send_update to UdoWeb.HeaderComponent to close itself — payment method
# selection more plausibly lives on a checkout page than in the header, so
# closing is left entirely to the parent via the message above. Wire it up:
#
# <.live_component module={UdoWeb.PaymentModal} id="payment-modal" open={@show_payment_modal} />
