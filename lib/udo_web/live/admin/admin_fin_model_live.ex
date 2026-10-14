defmodule UdoWeb.AdminFinModelLive do
  use UdoWeb, :live_view

  # /a/finmodel — one order, side by side: a typical app (DoorDash / Uber) vs BigShift.
  # Opened from the "Fin Models" card on /a. The admin edits the inputs; the bold
  # rows (Customer pays, Restaurant keeps, ...) are worked out by calc/1 as they type.
  # Save stores the inputs for every admin in Udo.Personalize under "adminFinModel".

  on_mount {UdoWeb.AdminLive, :require_admin}

  # Inputs for each column, as typed (strings). "%" or "$" picks how a fee is charged.
  @defaults [
    %{
      "name" => "Typical app (DoorDash / Uber, 30% plan)",
      "menu_price" => "30.00",
      "markup" => "4.50",
      "service_fee" => "15",
      "service_mode" => "%",
      "delivery" => "2.99",
      "tip" => "5.00",
      "commission" => "30",
      "commission_mode" => "%",
      "card_pct" => "0",
      "driver_base" => "2.50"
    },
    %{
      "name" => "BigShift",
      "menu_price" => "30.00",
      "markup" => "0",
      "service_fee" => "1.00",
      "service_mode" => "$",
      "delivery" => "5.99",
      "tip" => "5.00",
      "commission" => "1.50",
      "commission_mode" => "$",
      "card_pct" => "3",
      "driver_base" => "7.49"
    }
  ]

  @keys Map.keys(hd(@defaults))

  # Table rows, top to bottom. :gap is the empty row between sections.
  #   {:input, label, key}            a money box
  #   {:fee, label, key, mode_key}    a box plus a % / $ picker, and the $ it works out to
  #   {:pct, label, key, result}      a % box, and the $ it works out to
  #   {:total, label, result}         worked out, bold
  @rows [
    {:input, "Menu price", "menu_price"},
    {:input, "Menu markup", "markup"},
    {:total, "Food price", :food},
    {:fee, "Service fee", "service_fee", "service_mode"},
    {:input, "Delivery fee", "delivery"},
    {:input, "Tip", "tip"},
    {:total, "Customer pays", :customer_pays},
    :gap,
    {:fee, "Restaurant pays platform", "commission", "commission_mode"},
    {:pct, "Card processing (paid by restaurant)", "card_pct", :card},
    {:total, "Restaurant keeps", :restaurant_keeps},
    :gap,
    {:input, "Driver guaranteed (before tip)", "driver_base"},
    {:total, "Driver total with tip", :driver_total},
    :gap,
    {:total, "Platform keeps", :platform_keeps}
  ]

  @impl true
  def mount(_params, _session, socket) do
    saved = (Udo.Personalize.get()["adminFinModel"] || %{})["columns"]

    {:ok,
     assign(socket,
       page_title: "Fin Model · Admin",
       rows: @rows,
       columns: columns(saved)
     ), layout: {UdoWeb.Layouts, :admin}}
  end

  # Typing: recalculate, don't save.
  @impl true
  def handle_event("calc", %{"c" => params}, socket) do
    {:noreply, assign(socket, columns: columns_from_form(params, socket.assigns.columns))}
  end

  def handle_event("save", %{"c" => params}, socket) do
    admin = socket.assigns[:current_user]

    if Udo.Admin.AdminUsers.admin?(admin) do
      columns = columns_from_form(params, socket.assigns.columns)

      case Udo.Personalize.update(%{"adminFinModel" => %{"columns" => columns}}) do
        {:ok, _} ->
          {:noreply, socket |> assign(columns: columns) |> put_flash(:info, "Fin model saved.")}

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
     |> assign(columns: @defaults)
     |> put_flash(:info, "Back to the default numbers. Click Save to keep them.")}
  end

  # Saved columns, filling in any missing key from the defaults.
  defp columns([_, _] = saved) do
    saved
    |> Enum.zip(@defaults)
    |> Enum.map(fn {col, default} when is_map(col) -> Map.merge(default, Map.take(col, @keys)) end)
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
  Works out the order for one column of inputs. Returns dollar amounts as
  Decimals rounded to cents. Blank or bad numbers count as 0.
  """
  def calc(col) do
    food = add(num(col["menu_price"]), num(col["markup"]))
    service = fee(food, col["service_fee"], col["service_mode"])
    customer_pays = Enum.reduce([food, service, num(col["delivery"]), num(col["tip"])], &add/2)
    commission = fee(food, col["commission"], col["commission_mode"])
    card = fee(food, col["card_pct"], "%")
    restaurant_keeps = food |> sub(commission) |> sub(card)
    driver_total = add(num(col["driver_base"]), num(col["tip"]))

    %{
      food: food,
      service: service,
      customer_pays: customer_pays,
      commission: commission,
      card: card,
      restaurant_keeps: restaurant_keeps,
      driver_total: driver_total,
      platform_keeps: customer_pays |> sub(restaurant_keeps) |> sub(driver_total) |> sub(card)
    }
  end

  defp fee(food, value, "%"), do: food |> Decimal.mult(num(value)) |> Decimal.div(100) |> cents()
  defp fee(_food, value, _flat), do: num(value)

  defp num(value) do
    clean = String.replace(to_string(value), ["$", ",", "%", " "], "")

    case Decimal.parse(clean) do
      {d, ""} -> cents(d)
      _ -> Decimal.new(0)
    end
  end

  defp add(a, b), do: Decimal.add(a, b)
  defp sub(a, b), do: Decimal.sub(a, b)
  defp cents(d), do: Decimal.round(d, 2, :half_up)

  defp money(d) do
    if Decimal.negative?(d),
      do: "-$" <> Decimal.to_string(Decimal.abs(d), :normal),
      else: "$" <> Decimal.to_string(d, :normal)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, results: Enum.map(assigns.columns, &calc/1))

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
            One order, two apps. Change any box; the bold rows update as you type. Save keeps it for every admin.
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
                  <td class={["p-3 text-gray-700", elem(row, 0) == :total && "font-bold text-gray-900"]}>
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

        <.summary columns={@columns} results={@results} />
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
            const now = parseFloat(box.value.replace(/[$,%\s]/g, "")) || 0;
            const next = Math.max(0, Math.round((now + (e.key === "ArrowUp" ? step : -step)) * 100) / 100);
            box.value = box.value.includes(".") || step < 1 ? next.toFixed(2) : String(next);
            box.dispatchEvent(new Event("input", {bubbles: true}));
          });
        }
      }
    </script>
    """
  end

  attr :columns, :list, required: true
  attr :results, :list, required: true

  # Under the table: second column vs the first, for the customer and the driver.
  defp summary(assigns) do
    [typical, ours] = assigns.results

    assigns =
      assign(assigns,
        typical_name: hd(assigns.columns)["name"],
        ours_name: List.last(assigns.columns)["name"],
        saved: sub(typical.customer_pays, ours.customer_pays),
        driver_more: sub(ours.driver_total, typical.driver_total)
      )

    ~H"""
    <div id="fin-summary" class="rounded-2xl border border-green-200 bg-green-50 p-4 text-sm text-gray-800 space-y-1">
      <p id="fin-customer-saved">
        With {@ours_name}, the customer
        <b>{if Decimal.negative?(@saved), do: "pays #{money(Decimal.abs(@saved))} more", else: "saves #{money(@saved)}"}</b>
        compared to {@typical_name}.
      </p>
      <p id="fin-driver-more">
        The driver makes
        <b>{if Decimal.negative?(@driver_more), do: "#{money(Decimal.abs(@driver_more))} less", else: "#{money(@driver_more)} more"}</b>
        with {@ours_name}.
      </p>
    </div>
    """
  end

  attr :row, :any, required: true
  attr :col, :map, required: true
  attr :i, :integer, required: true
  attr :result, :map, required: true

  defp cell(%{row: {:total, _label, key}} = assigns) do
    assigns = assign(assigns, key: key)

    ~H"""
    <span id={"c-#{@i}-#{@key}"} class="font-bold text-gray-900">{money(@result[@key])}</span>
    """
  end

  defp cell(%{row: {:input, _label, key}} = assigns) do
    assigns = assign(assigns, key: key)

    ~H"""
    <.number_box i={@i} key={@key} value={@col[@key]} prefix="$" />
    """
  end

  defp cell(%{row: {:fee, _label, key, mode_key}} = assigns) do
    result = if key == "service_fee", do: :service, else: :commission
    assigns = assign(assigns, key: key, mode_key: mode_key, result_key: result)

    ~H"""
    <div class="flex items-center gap-2">
      <.number_box i={@i} key={@key} value={@col[@key]} />
      <select
        id={"c-#{@i}-#{@mode_key}"}
        name={"c[#{@i}][#{@mode_key}]"}
        class="rounded-lg border border-gray-200 px-2 py-1"
      >
        <option value="%" selected={@col[@mode_key] == "%"}>%</option>
        <option value="$" selected={@col[@mode_key] != "%"}>$ flat</option>
      </select>
      <span :if={@col[@mode_key] == "%"} id={"c-#{@i}-#{@result_key}"} class="text-gray-500">
        = {money(@result[@result_key])}
      </span>
    </div>
    """
  end

  defp cell(%{row: {:pct, _label, key, result}} = assigns) do
    assigns = assign(assigns, key: key, result_key: result)

    ~H"""
    <div class="flex items-center gap-2">
      <.number_box i={@i} key={@key} value={@col[@key]} />
      <span class="text-gray-500">%</span>
      <span id={"c-#{@i}-#{@result_key}"} class="text-gray-500">
        {if Decimal.eq?(@result[@result_key], 0),
          do: "covered by app",
          else: "= " <> money(@result[@result_key])}
      </span>
    </div>
    """
  end

  attr :i, :integer, required: true
  attr :key, :string, required: true
  attr :value, :string, required: true
  attr :prefix, :string, default: nil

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
        class="w-24 rounded-lg border border-gray-200 px-2 py-1 text-gray-900"
      />
    </div>
    """
  end
end
