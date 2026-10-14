defmodule UdoWeb.AdminFinModelLive do
  use UdoWeb, :live_view

  # /a/finmodel — one order, side by side: a typical app (DoorDash / Uber) vs BigShift.
  # Opened from the "Fin Models" card on /a. The admin edits the inputs; the bold
  # rows (Customer pays, Restaurant keeps, ...) are worked out by calc/1 as they type.
  # Save stores the inputs for every admin in Udo.Personalize under "adminFinModel".

  on_mount {UdoWeb.AdminLive, :require_admin}

  # Each column, as typed (strings). *_note is the free text after an amount,
  # e.g. "(15%)" or "flat". The rows match Jay's table, top to bottom.
  @defaults [
    %{
      "name" => "Typical app (DoorDash / Uber, 30% plan)",
      "food" => "34.50",
      "food_note" => "(menu marked up $4.50)",
      "service" => "5.18",
      "service_note" => "(15%)",
      "delivery" => "2.99",
      "tip" => "5.00",
      "commission" => "10.35",
      "commission_note" => "(30%)",
      "card" => "0",
      "card_note" => "covered by app",
      "driver_base" => "2.50",
      "driver_note" => "minimum, often more with distance",
      "driver_total_note" => "+",
      "platform" => "~$6.40",
      "platform_note" => "(13.5% of order value)"
    },
    %{
      "name" => "BigShift",
      "food" => "30.00",
      "food_note" => "",
      "service" => "1.00",
      "service_note" => "",
      "delivery" => "5.99",
      "tip" => "5.00",
      "commission" => "1.50",
      "commission_note" => "flat",
      "card" => "0.90",
      "card_note" => "",
      "driver_base" => "7.49",
      "driver_note" => "",
      "driver_total_note" => "",
      "platform" => "$1.00",
      "platform_note" => ""
    }
  ]

  @keys Map.keys(hd(@defaults))

  # Table rows, top to bottom. :gap is the empty row between sections.
  #   {:input, label, key, note_key}    a money box (+ note box)
  #   {:total, label, result, note_key} worked out by calc/1, bold (+ note box)
  #   {:typed, label, key, note_key}    a bold box, typed, not worked out
  @rows [
    {:input, "Food price", "food", "food_note"},
    {:input, "Service fee", "service", "service_note"},
    {:input, "Delivery fee", "delivery", nil},
    {:input, "Tip", "tip", nil},
    {:total, "Customer pays", :customer_pays, nil},
    :gap,
    {:input, "Restaurant pays platform", "commission", "commission_note"},
    {:input, "Card processing (~3%)", "card", "card_note"},
    {:total, "Restaurant keeps", :restaurant_keeps, nil},
    :gap,
    {:input, "Driver guaranteed (before tip)", "driver_base", "driver_note"},
    {:total, "Driver total with tip", :driver_total, "driver_total_note"},
    :gap,
    {:typed, "Platform keeps", "platform", "platform_note"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    saved = (Udo.Personalize.get()["adminFinModel"] || %{})["columns"]

    {:ok,
     assign(socket,
       page_title: "Fin Model · Admin",
       rows: @rows
     )
     |> put_columns(columns(saved)), layout: {UdoWeb.Layouts, :admin}}
  end

  # Typing: recalculate, don't save.
  @impl true
  def handle_event("calc", %{"c" => params}, socket) do
    {:noreply, put_columns(socket, columns_from_form(params, socket.assigns.columns))}
  end

  def handle_event("save", %{"c" => params}, socket) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin) do
      columns = columns_from_form(params, socket.assigns.columns)

      case Udo.Personalize.update(%{"adminFinModel" => %{"columns" => columns}}) do
        {:ok, _} ->
          {:noreply, socket |> put_columns(columns) |> put_flash(:info, "Fin model saved.")}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Couldn't save. Please try again.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Admins only.")}
    end
  end

  def handle_event("reset", _params, socket) do
    {:noreply,
     socket
     |> put_columns(@defaults)
     |> put_flash(:info, "Back to the default numbers. Click Save to keep them.")}
  end

  # The inputs plus everything worked out from them (bold rows, the summary),
  # set together so the table and the text under it always match.
  defp put_columns(socket, columns) do
    [typical, ours] = results = Enum.map(columns, &calc/1)

    assign(socket,
      columns: columns,
      results: results,
      saved: sub(typical.customer_pays, ours.customer_pays),
      driver_more: sub(ours.driver_total, typical.driver_total),
      restaurant_more: sub(ours.restaurant_keeps, typical.restaurant_keeps),
      platform_more: sub(num(List.last(columns)["platform"]), num(hd(columns)["platform"]))
    )
  end

  # Saved columns, filling in any missing key from the defaults.
  defp columns([_, _] = saved) do
    saved
    |> Enum.zip(@defaults)
    |> Enum.map(fn {col, default} when is_map(col) ->
      Map.merge(default, Map.take(col, @keys))
    end)
  end

  defp columns(_saved), do: @defaults

  # Form params come as %{"0" => %{...}, "1" => %{...}}.
  defp columns_from_form(params, current) do
    current
    |> Enum.with_index()
    |> Enum.map(fn {col, i} ->
      typed = Map.take(params[to_string(i)] || %{}, @keys)
      Map.merge(col, Map.new(typed, fn {k, v} -> {k, to_string(v)} end))
    end)
  end

  @doc """
  Works out the bold rows for one column of inputs. Returns dollar amounts as
  Decimals rounded to cents. Blank or bad numbers count as 0.
  """
  def calc(col) do
    food = num(col["food"])
    tip = num(col["tip"])

    %{
      customer_pays: Enum.reduce([num(col["service"]), num(col["delivery"]), tip], food, &add/2),
      restaurant_keeps: food |> sub(num(col["commission"])) |> sub(num(col["card"])),
      driver_total: add(num(col["driver_base"]), tip)
    }
  end

  defp num(value) do
    clean = String.replace(to_string(value), ["$", ",", "%", "~", " "], "")

    case Decimal.parse(clean) do
      {d, ""} -> cents(d)
      _ -> Decimal.new(0)
    end
  end

  defp add(a, b), do: Decimal.add(a, b)
  defp sub(a, b), do: Decimal.sub(a, b)
  defp cents(d), do: Decimal.round(d, 2, :half_up)

  defp more_or_less(d) do
    if Decimal.negative?(d),
      do: "#{money(Decimal.abs(d))} less",
      else: "#{money(d)} more"
  end

  defp money(d) do
    if Decimal.negative?(d),
      do: "-$" <> Decimal.to_string(Decimal.abs(d), :normal),
      else: "$" <> Decimal.to_string(d, :normal)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-4xl mx-auto">
      <form
        id="fin-model-form"
        phx-hook=".ArrowStep"
        phx-change="calc"
        phx-submit="save"
        class="space-y-4"
      >
        <div>
          <div class="flex flex-wrap items-center gap-3 mb-1">
            <.link navigate={~p"/a"} class="text-gray-400 hover:text-gray-600 transition">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  stroke-width="2"
                  d="M15 19l-7-7 7-7"
                />
              </svg>
            </.link>
            <h1 class="text-2xl font-bold text-gray-900">💲 Fin Model</h1>
            <div class="ml-auto flex gap-2">
              <button
                type="button"
                id="fin-reset"
                phx-click="reset"
                class="px-4 py-2 rounded-lg border border-gray-200 bg-white text-sm font-semibold text-gray-700 hover:bg-gray-50"
              >
                Reset to defaults
              </button>
              <button
                type="submit"
                id="fin-save"
                class="px-5 py-2 rounded-lg bg-orange-500 text-white text-sm font-semibold shadow-sm hover:bg-orange-600"
              >
                Save
              </button>
            </div>
          </div>
          <p class="text-sm text-gray-500">
            One order, two apps. Change any box; Customer pays, Restaurant keeps and Driver total update as you type. Save keeps it for every admin.
          </p>
        </div>

        <div class="overflow-x-auto rounded-2xl border border-gray-200 bg-white">
          <table class="w-full text-sm">
            <thead>
              <tr class="border-b border-gray-200 bg-gray-50">
                <th class="p-3 text-left w-1/3"></th>
                <th :for={{col, i} <- Enum.with_index(@columns)} class="p-3 text-left">
                  <input
                    type="text"
                    id={"c-#{i}-name"}
                    name={"c[#{i}][name]"}
                    value={col["name"]}
                    class="w-full min-w-40 rounded-lg border border-gray-200 px-2 py-1 font-semibold text-gray-900"
                  />
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={row <- @rows}
                class={[row == :gap && "h-4", row != :gap && "border-b border-gray-100"]}
              >
                <%= if row != :gap do %>
                  <td class="p-3 font-semibold text-gray-900">
                    {elem(row, 1)}
                  </td>
                  <td :for={{col, i} <- Enum.with_index(@columns)} class="p-3">
                    <.cell row={row} col={col} i={i} result={Enum.at(@results, i)} />
                  </td>
                <% end %>
              </tr>
            </tbody>
          </table>
        </div>

        <.summary
          typical_name={hd(@columns)["name"]}
          ours_name={List.last(@columns)["name"]}
          saved={@saved}
          driver_more={@driver_more}
          restaurant_more={@restaurant_more}
          platform_more={@platform_more}
        />
      </form>
      <p class="mt-2 text-xs text-gray-400">
        Tip: in a number box, ↑ / ↓ adds or takes away 50 cents (0.50). Shift + ↑ / ↓ = 10. Option (Alt) + ↑ / ↓ = 1 cent.
      </p>
    </div>

    <%!-- ↑/↓ in a number box steps its value, then fires "input" so phx-change recalculates. --%>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ArrowStep">
      export default {
        mounted() {
          this.el.addEventListener("keydown", e => {
            const box = e.target;
            if (!box.matches("input[data-step]") || (e.key !== "ArrowUp" && e.key !== "ArrowDown")) return;
            e.preventDefault();
            const step = e.shiftKey ? 10 : e.altKey ? 0.01 : 0.5;
            const m = box.value.match(/\d+(\.\d+)?/);
            const now = m ? parseFloat(m[0]) : 0;
            const next = Math.max(0, Math.round((now + (e.key === "ArrowUp" ? step : -step)) * 100) / 100);
            const text = (m && m[0].includes(".")) || step < 1 ? next.toFixed(2) : String(next);
            box.value = m ? box.value.replace(m[0], text) : text;
            box.dispatchEvent(new Event("input", {bubbles: true}));
          });
        }
      }
    </script>
    """
  end

  attr :typical_name, :string, required: true
  attr :ours_name, :string, required: true
  attr :saved, :any, required: true
  attr :driver_more, :any, required: true
  attr :restaurant_more, :any, required: true
  attr :platform_more, :any, required: true

  # Under the table: second column vs the first, for the customer, driver, restaurant and platform.
  defp summary(assigns) do
    ~H"""
    <div
      id="fin-summary"
      class="rounded-2xl border border-green-200 bg-green-50 p-4 text-sm text-gray-800 space-y-1"
    >
      <p id="fin-customer-saved">
        With {@ours_name}, the customer
        <b>{if Decimal.negative?(@saved),
          do: "pays #{money(Decimal.abs(@saved))} more",
          else: "saves #{money(@saved)}"}</b>
        compared to {@typical_name}.
      </p>
      <p id="fin-driver-more">
        The driver makes
        <b>{more_or_less(@driver_more)}</b>
        with {@ours_name}.
      </p>
      <p id="fin-restaurant-more">
        The restaurant keeps <b>{more_or_less(@restaurant_more)}</b> with {@ours_name}.
      </p>
      <p id="fin-platform-more">
        {@ours_name} keeps <b>{more_or_less(@platform_more)}</b> than {@typical_name}.
      </p>
    </div>
    """
  end

  attr :row, :any, required: true
  attr :col, :map, required: true
  attr :i, :integer, required: true
  attr :result, :map, required: true

  defp cell(%{row: {:total, _label, key, note_key}} = assigns) do
    assigns = assign(assigns, key: key, note_key: note_key)

    ~H"""
    <div class="flex items-center gap-1">
      <span id={"c-#{@i}-#{@key}"} class="font-bold text-gray-900">{money(@result[@key])}</span>
      <.note_box :if={@note_key} i={@i} key={@note_key} value={@col[@note_key]} />
    </div>
    """
  end

  defp cell(%{row: {kind, _label, key, note_key}} = assigns) do
    assigns = assign(assigns, key: key, note_key: note_key, bold: kind == :typed)

    ~H"""
    <div class="flex items-center gap-1">
      <.number_box i={@i} key={@key} value={@col[@key]} prefix={!@bold && "$"} bold={@bold} />
      <.note_box :if={@note_key} i={@i} key={@note_key} value={@col[@note_key]} />
    </div>
    """
  end

  attr :i, :integer, required: true
  attr :key, :string, required: true
  attr :value, :string, required: true

  # Free text after a value ("or more"). No data-step: arrows don't change it.
  defp note_box(assigns) do
    ~H"""
    <input
      type="text"
      id={"c-#{@i}-#{@key}"}
      name={"c[#{@i}][#{@key}]"}
      value={@value}
      placeholder="note"
      phx-debounce="200"
      class="w-64 rounded-lg border border-gray-100 px-2 py-1 text-gray-700"
    />
    """
  end

  attr :i, :integer, required: true
  attr :key, :string, required: true
  attr :value, :string, required: true
  attr :prefix, :any, default: nil
  attr :bold, :boolean, default: false

  defp number_box(assigns) do
    ~H"""
    <div class="flex items-center gap-1">
      <span :if={@prefix} class="text-gray-400">{@prefix}</span>
      <input
        type="text"
        inputmode="decimal"
        id={"c-#{@i}-#{@key}"}
        name={"c[#{@i}][#{@key}]"}
        value={@value}
        data-step
        phx-debounce="200"
        class={[
          "w-24 rounded-lg border border-gray-200 px-2 py-1 text-gray-900",
          @bold && "font-bold"
        ]}
      />
    </div>
    """
  end
end
