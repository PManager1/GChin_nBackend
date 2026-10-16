defmodule UdoWeb.MerchantLive do
  use UdoWeb, :live_view

  # Merchant home for a restaurant that claimed a founding seat (copied from testPages/merchant-home.html).
  # The store card is real for an owner (their brand, Udo.Brands.owner_view/1, and their code);
  # everyone else sees the sample store. Savings, restaurants and drivers are still sample data, and
  # the page says so. The owner sees their state: waiting for Jay's approval, approved (not live
  # yet) or live. "Edit store details" (owner only) fixes the street and suite, and the name until
  # Jay approves. The code is read-only (it's printed on cards; Jay changes it on /a/refer). The
  # driver card, PDF and invite link only show once Jay has approved the owner.
  # First visit after a claim (/owner, /claimstore → ?claim=TOKEN, or a logged-in user with an
  # unfinished claim): the setup box (UdoWeb.MerchantSetupComponent) logs them in by text code and
  # makes their brand.
  # The preview switches, menu import and driver reminders are LiveView events. Copy buttons and the
  # menu file picker run in the browser (.MerchantPage hook). The driver card QR is real (EQRCode) and
  # points at /d/CODE on the live site; "Card (PDF)" downloads it as a print sheet (card_pdf/0).
  # "Order direct slips (PDF)" downloads 8 bag slips for customers (slips_pdf/2).
  # Page colors use "o-" prefixed Tailwind names (see app.css), same system as /owner.

  # ---- Sample data (from the server in the real page) ----
  @saved %{orders: 20, avg: 30, rate: 30, at: "Oct 12"}
  @delivered %{count: 6, avg: 30}
  @restaurants [
    %{name: "Lalibela Café", joined: true},
    %{name: "Rosa's Bakery", joined: true},
    %{name: "Taj Grill", joined: true},
    %{name: "Mama Lu's Kitchen", joined: false}
  ]
  @drivers [
    %{name: "Marcus T.", app: :active, deliveries: 14},
    %{name: "Dana R.", app: :active, deliveries: 9},
    %{name: "Leo K.", app: :active, deliveries: 2},
    %{name: "Sam O.", app: :installed, deliveries: 0},
    %{name: "Priya N.", app: :installed, deliveries: 0},
    %{name: "Ade B.", app: :invited, deliveries: nil},
    %{name: "Chris W.", app: :invited, deliveries: nil}
  ]
  @store %{name: "Ben's Pho House", address: "412 H St NE, Washington, DC 20002", zip: "20002"}
  @code "K7P2"
  # Printed cards say BigShift, not Udo.SiteVariables.company_name() (its default is "U-DO"):
  # a card stays on a counter for months, so it can't follow a site setting.
  @print_brand "BigShift"

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns[:current_user]
    {setup_claim, token} = setup_claim(params["claim"], user)

    {:ok,
     assign(socket,
       cart_count: 0,
       current_address: nil,
       full_bleed: true,
       show_header: false,
       show_footer: true,
       talk_to_jay_kind: "restaurant",
       company: Udo.SiteVariables.company_name(),
       has_estimate: true,
       menu_done: false,
       reminded: MapSet.new(),
       saved: @saved,
       savings: savings(@saved, @delivered),
       restaurants: @restaurants,
       drivers: @drivers,
       editing: false,
       store_error: nil,
       setup_claim: setup_claim,
       claim_token: token
     )
     |> assign_merchant(merchant(user)), layout: {UdoWeb.Layouts, :app}}
  end

  # Which claim the setup box is for, and the ?claim= value to come back with after logging in.
  # The link works until the owner logs in with the claim's phone; after that only that account
  # can use it (someone else holding the link can't take the claim over). Without a link, a
  # logged-in user's own unfinished claim brings the box back.
  defp setup_claim(token, user) do
    lead = Udo.Leads.claim_from_token(token)
    mine? = user && lead && Udo.Leads.phone_digits(user.phone) == lead.phone

    cond do
      lead && lead.data["setup_done_at"] -> {nil, nil}
      lead && lead.data["phone_verified_at"] && !mine? -> {nil, nil}
      lead -> {lead, token}
      claim = Udo.Leads.unfinished_claim_for(user) -> {claim, Udo.Leads.claim_token(claim)}
      true -> {nil, nil}
    end
  end

  @doc """
  What /merchant and its PDF show: the user's brand (`mode` :owner, `state` :waiting, :approved
  or :live, see Udo.Brands.owner_view/1) or the sample store (`mode` :sample, also when logged
  out). `cards?`: the driver card, PDF and invite link can show; for a real brand only once Jay
  approved the owner, so every printed code is final.
  """
  def merchant(user) do
    case user && Udo.Brands.owner_view(user) do
      %{} = view ->
        user = Udo.Referrals.ensure_code(user)
        approved? = view.state != :waiting

        %{
          mode: :owner,
          state: view.state,
          owner: view,
          confirmed?: approved?,
          cards?: approved?,
          store: store_from(view),
          code: user.referral_code
        }

      nil ->
        %{mode: :sample, state: nil, owner: nil, confirmed?: false, cards?: true, store: @store, code: @code}
    end
  end

  defp store_from(%{brand: brand, location: location}),
    do: %{name: brand.name, address: Udo.Brands.location_address(location), zip: location && location.zip_code}

  defp assign_merchant(socket, m) do
    menu_url = m.owner && m.owner.lead && m.owner.lead.data["menu_url"]

    assign(socket,
      mode: m.mode,
      state: m.state,
      owner: m.owner,
      menu_done: if(m.mode == :owner, do: menu_url != nil, else: socket.assigns[:menu_done] || false),
      menu_url: menu_url,
      confirmed?: m.confirmed?,
      cards?: m.cards?,
      store: m.store,
      code: m.code,
      driver_url: driver_url(m.code),
      qr_svg: qr_svg(driver_url(m.code)),
      invite_url: public_url() <> "/claimstore?ref=" <> m.code
    )
  end

  # ---- Savings: same math as /how (20/day, $30, 30% -> $4,763/mo) ----
  def savings(saved, delivered) do
    per = keep_per_order(saved.avg, saved.rate)
    month = per * saved.orders * 365 / 12

    %{
      per_order: per,
      monthly: month,
      yearly: month * 12,
      kept: keep_per_order(delivered.avg, saved.rate) * delivered.count
    }
  end

  defp keep_per_order(avg, rate), do: max(0, avg * rate / 100 - (avg * 0.029 + 0.30))

  # ---- Driver card: QR + printable PDF ----

  defp public_url, do: Application.fetch_env!(:udo, :public_url)

  @doc "The link on a driver card. Always the live site (config :udo, :public_url), never localhost."
  def driver_url(code \\ @code), do: public_url() <> "/d/" <> code

  @doc "The QR for a link. Level Q (about 25% can be smudged or covered and it still scans)."
  def qr(url), do: EQRCode.encode(url, :q)

  # Inline SVG for the page. It scales with its box (viewBox). EQRCode already draws a 2-cell
  # white border; the box's padding adds 2 more, so there are 4 cells of white all round.
  defp qr_svg(url) do
    url
    |> qr()
    |> EQRCode.svg(viewbox: true, background_color: "#FFFFFF")
    |> String.replace(~r/<\?xml[^>]*>\s*/, "")
  end

  # US Letter with one big card in the middle: the 3.75 x 5.75 in card drawn at 1.6x (6 x 9.2 in,
  # QR about 5.7 in), over half an inch of margin all round (home printers can't print the outer
  # quarter inch), a dashed cut line, and a note to print at 100%. Hand-written PDF: one page, the
  # built-in Helvetica fonts, nothing embedded.
  @page_w 612
  @page_h 792
  @card_w 270
  @card_h 414
  # QR plus its 4-cell white border. EQRCode's matrix has a 2-cell border, so 2 more are added on
  # each side. 29-cell QR (codes up to ~7 characters) → about 200 pt (2.8 in); longer codes give
  # more cells, and the QR itself stays over 180 pt.
  @qr_box 255
  @green {0.118, 0.431, 0.278}
  @scale 1.6

  @doc "The driver card print sheet (PDF binary). Defaults to the sample store."
  def card_pdf(store_name \\ @store.name, code \\ @code) do
    w = @card_w * @scale
    h = @card_h * @scale
    x = (@page_w - w) / 2
    y = (@page_h - h) / 2

    content =
      IO.iodata_to_binary([
        place(card_ops(store_name, code), x, y, @scale),
        "q [4 3] 0 d 0.5 w 0.6 G\n",
        n(x), " ", n(y), " ", n(w), " ", n(h), " re S\n",
        "Q\n",
        text_centered("Print at Actual size / 100%. Cut along the dashed lines.", :regular, 8, @page_w / 2, 40, {0.35, 0.35, 0.35})
      ])

    build_pdf(content)
  end

  @doc "Where an order-direct slip's QR goes: the live site's home page, never localhost."
  def home_url, do: public_url() <> "/"

  # Order-direct bag slips: 8 tall tickets (4 across, 2 down) on US Letter, like the "Tell your
  # regulars" sample on /how. Each is 135 x 342 pt (1.9 x 4.75 in) with a dashed cut line.
  @slip_w 135
  @slip_h 342
  @slip_qr 125

  @doc """
  The order-direct slips print sheet (PDF binary). The company name is the site variable
  (Udo.SiteVariables.company_name/0), passed in by the caller.
  """
  def slips_pdf(store_name, company) do
    slip = slip_ops(store_name, company)
    left = (@page_w - 4 * @slip_w) / 2
    bottom = (@page_h - 2 * @slip_h) / 2
    spots = for row <- 0..1, col <- 0..3, do: {left + col * @slip_w, bottom + row * @slip_h}

    content =
      IO.iodata_to_binary([
        for({x, y} <- spots, do: place(slip, x, y, 1)),
        "q [4 3] 0 d 0.5 w 0.6 G\n",
        for({x, y} <- spots, do: [n(x), " ", n(y), " ", n(@slip_w), " ", n(@slip_h), " re S\n"]),
        "Q\n",
        text_centered("Print at Actual size / 100%. Cut along the dashed lines.", :regular, 8, @page_w / 2, 40, {0.35, 0.35, 0.35})
      ])

    build_pdf(content)
  end

  # One slip, drawn at (0, 0), top to bottom: thanks line, store, perforation, "Order direct next
  # time.", the money line, QR to the home page, company name and site address.
  defp slip_ops(store_name, company) do
    cx = @slip_w / 2
    max_w = @slip_w - 16
    {r, g, b} = @green
    grey = {0.35, 0.35, 0.35}
    qr_y = 83
    site = String.replace(home_url(), ~r{^https?://|/$}, "")

    [
      text_centered("THANKS FOR ORDERING FROM", :regular, 6.5, cx, 318, grey, max_w),
      text_centered(store_name, :bold, 13, cx, 300, {0, 0, 0}, max_w),
      "q [2 2] 0 d 0.5 w 0.6 G 12 286 m ", n(@slip_w - 12), " 286 l S Q\n",
      text_centered("Order direct", :bold, 16, cx, 262, {0, 0, 0}, max_w),
      text_centered("next time.", :bold, 16, cx, 244, {0, 0, 0}, max_w),
      text_centered("Same food. More of your", :regular, 7.5, cx, 228, grey, max_w),
      text_centered("money stays with us.", :regular, 7.5, cx, 219, grey, max_w),
      qr_ops(qr(home_url()), (@slip_w - @slip_qr) / 2, qr_y, @slip_qr),
      text_centered(company, :bold, 14, cx, qr_y - 20, {r, g, b}, max_w),
      text_centered(site, :regular, 7, cx, qr_y - 32, grey, max_w)
    ]
  end

  # Draws ops (made at 0, 0) at (x, y), scaled up by s.
  defp place(ops, x, y, s), do: ["q ", n(s), " 0 0 ", n(s), " ", n(x), " ", n(y), " cm\n", ops, "Q\n"]

  # One card, drawn at (0, 0). Height budget (414): header 36, gap 8, title 16, store 20, gap 4,
  # QR box 255, gap 4, code + link 16, footer 14, bottom padding 10 = 383.
  defp card_ops(store_name, code) do
    cx = @card_w / 2
    {r, g, b} = @green
    qr_y = @card_h - 36 - 8 - 16 - 20 - 4 - @qr_box
    link = String.replace(driver_url(code), ~r{^https?://}, "")

    [
      "1 1 1 rg 0 0 ", n(@card_w), " ", n(@card_h), " re f\n",
      n(r), " ", n(g), " ", n(b), " rg 0 ", n(@card_h - 36), " ", n(@card_w), " 36 re f\n",
      text_centered(@print_brand, :bold, 18, cx, @card_h - 24, {1, 1, 1}),
      text_centered("Drivers: scan to pick up orders", :regular, 11, cx, @card_h - 36 - 8 - 12, {0.2, 0.2, 0.2}),
      text_centered(store_name, :bold, 16, cx, @card_h - 36 - 8 - 16 - 15, {0, 0, 0}),
      qr_ops(qr(driver_url(code)), (@card_w - @qr_box) / 2, qr_y),
      text_centered("CODE " <> code <> " \u00B7 " <> link, :bold, 10, cx, qr_y - 4 - 12, {0, 0, 0}),
      text_centered("Drivers keep 100% of the delivery fee and tips", :regular, 8, cx, qr_y - 4 - 16 - 10, {0.35, 0.35, 0.35})
    ]
  end

  # White box, then each run of dark cells in a row as one black rectangle.
  defp qr_ops(%EQRCode.Matrix{matrix: matrix}, x0, y0, box \\ @qr_box) do
    rows = Tuple.to_list(matrix)
    size = length(rows)
    cell = box / (size + 4)

    runs =
      for {row, r} <- Enum.with_index(rows),
          {start, len} <- dark_runs(Tuple.to_list(row)) do
        [n(x0 + (start + 2) * cell), " ", n(y0 + box - (r + 3) * cell), " ", n(len * cell), " ", n(cell), " re\n"]
      end

    ["1 1 1 rg ", n(x0), " ", n(y0), " ", n(box), " ", n(box), " re f\n0 0 0 rg\n", runs, "f\n"]
  end

  defp dark_runs(cells) do
    cells
    |> Enum.with_index()
    |> Enum.chunk_by(fn {v, _} -> v == 1 end)
    |> Enum.filter(fn [{v, _} | _] -> v == 1 end)
    |> Enum.map(fn [{_, start} | _] = run -> {start, length(run)} end)
  end

  # Centered text, shrunk to fit max_w (the card's width by default; 9 pt at the smallest), then
  # cut with "...".
  defp text_centered(text, font, size, cx, y, {r, g, b}, max_w \\ @card_w - 32) do
    text = pdf_text(text)
    size = size |> min(max_w * 1000 / max(text_units(text, font), 1)) |> max(9) |> min(size)
    text = fit(text, font, size, max_w)
    w = text_units(text, font) * size / 1000
    f = if font == :bold, do: "/F2", else: "/F1"

    ["BT ", n(r), " ", n(g), " ", n(b), " rg ", f, " ", n(size), " Tf ", n(cx - w / 2), " ", n(y), " Td (", escape(text), ") Tj ET\n"]
  end

  defp fit(text, font, size, max_w) do
    if text_units(text, font) * size / 1000 <= max_w or byte_size(text) <= 3,
      do: text,
      else: fit(binary_part(text, 0, byte_size(text) - 4) <> "...", font, size, max_w)
  end

  # Helvetica / Helvetica-Bold widths (1/1000 em) for ASCII 32..126; anything else counts as 556.
  @helv ~w(278 278 355 556 556 889 667 191 333 333 389 584 278 333 278 278 556 556 556 556 556 556 556 556 556 556 278 278 584 584 584 556 1015 667 667 722 722 667 611 778 722 278 500 667 556 833 722 778 667 778 722 667 611 722 667 944 667 667 611 278 278 278 469 556 333 556 556 500 556 556 278 556 556 222 222 500 222 833 556 556 556 556 333 500 278 556 500 722 500 500 500 334 260 334 584)
         |> Enum.map(&String.to_integer/1) |> List.to_tuple()
  @helv_bold ~w(278 333 474 556 556 889 722 238 333 333 389 584 278 333 278 278 556 556 556 556 556 556 556 556 556 556 333 333 584 584 584 611 975 722 722 722 722 667 611 778 722 278 556 722 611 833 722 778 667 778 722 667 611 722 667 944 667 667 611 333 278 333 584 556 333 556 611 556 611 556 333 611 611 278 278 556 278 889 611 611 611 611 389 556 333 611 556 778 556 556 500 389 280 389 584)
              |> Enum.map(&String.to_integer/1) |> List.to_tuple()

  defp text_units(text, font) do
    widths = if font == :bold, do: @helv_bold, else: @helv
    for <<c <- text>>, reduce: 0, do: (acc -> acc + if(c in 32..126, do: elem(widths, c - 32), else: 556))
  end

  # UTF-8 → the fonts' WinAnsi (Latin-1 covers "Café" and "·"); anything else becomes "?".
  defp pdf_text(text) do
    text
    |> String.graphemes()
    |> Enum.map(fn g ->
      case :unicode.characters_to_binary(g, :utf8, :latin1) do
        bin when is_binary(bin) -> bin
        _ -> "?"
      end
    end)
    |> IO.iodata_to_binary()
  end

  defp escape(text), do: text |> String.replace("\\", "\\\\") |> String.replace("(", "\\(") |> String.replace(")", "\\)")

  defp n(x) when is_integer(x), do: Integer.to_string(x)
  defp n(x), do: :erlang.float_to_binary(x * 1.0, decimals: 2)

  defp build_pdf(content) do
    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 #{@page_w} #{@page_h}] " <>
        "/Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> /Contents 4 0 R >>",
      "<< /Length #{byte_size(content)} >>\nstream\n" <> content <> "\nendstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"
    ]

    header = "%PDF-1.4\n%" <> <<0xE2, 0xE3, 0xCF, 0xD3>> <> "\n"

    {body, offsets, _} =
      objects
      |> Enum.with_index(1)
      |> Enum.reduce({[], [], byte_size(header)}, fn {obj, i}, {acc, offs, pos} ->
        chunk = "#{i} 0 obj\n" <> obj <> "\nendobj\n"
        {[acc, chunk], [pos | offs], pos + byte_size(chunk)}
      end)

    xref_pos = byte_size(header) + IO.iodata_length(body)
    count = length(objects) + 1

    xref = [
      "xref\n0 #{count}\n0000000000 65535 f \n",
      offsets |> Enum.reverse() |> Enum.map(&(String.pad_leading(Integer.to_string(&1), 10, "0") <> " 00000 n \n"))
    ]

    IO.iodata_to_binary([
      header,
      body,
      xref,
      "trailer\n<< /Size #{count} /Root 1 0 R >>\nstartxref\n#{xref_pos}\n%%EOF\n"
    ])
  end

  @impl true
  def handle_event("toggle_estimate", _params, socket),
    do: {:noreply, update(socket, :has_estimate, &(!&1))}

  def handle_event("toggle_menu", _params, socket),
    do: {:noreply, update(socket, :menu_done, &(!&1))}

  # Mockup: an upload flips the menu step to done (files aren't stored yet; owners send the link).
  def handle_event("menu_uploaded", _params, socket), do: {:noreply, assign(socket, menu_done: true)}

  # An owner's menu link is saved on their claim; Jay turns it into products in the back office.
  def handle_event("import_menu", %{"menu_link" => link}, %{assigns: %{mode: :owner, owner: %{lead: %Udo.Lead{} = lead}}} = socket) do
    link = link |> to_string() |> String.trim() |> String.slice(0, 300)

    cond do
      not Regex.match?(~r/^https?:\/\/\S+$/i, link) ->
        {:noreply, put_flash(socket, :error, "The menu link should start with https://")}

      match?({:ok, _}, Udo.Leads.update_claim(lead, %{"menu_url" => link})) ->
        {:noreply, socket |> assign_merchant(merchant(socket.assigns.current_user)) |> put_flash(:info, "Menu link sent. Jay adds your menu.")}

      true ->
        {:noreply, put_flash(socket, :error, "Couldn't save. Please try again.")}
    end
  end

  def handle_event("import_menu", %{"menu_link" => link}, socket) do
    if String.trim(link) == "",
      do: {:noreply, socket},
      else: {:noreply, assign(socket, menu_done: true)}
  end

  def handle_event("remind", %{"name" => name}, socket),
    do: {:noreply, update(socket, :reminded, &MapSet.put(&1, name))}

  # ---- Edit store details (owner only) ----

  def handle_event("edit_store", _params, %{assigns: %{mode: :owner}} = socket),
    do: {:noreply, assign(socket, editing: true, store_error: nil)}

  def handle_event("edit_store", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, assign(socket, editing: false, store_error: nil)}

  def handle_event("save_store", params, %{assigns: %{mode: :owner, current_user: user}} = socket) do
    case Udo.Brands.update_owner_store(user, params) do
      {:ok, _location} ->
        {:noreply,
         socket
         |> assign_merchant(merchant(user))
         |> assign(editing: false, store_error: nil)
         |> put_flash(:info, "Store details saved.")}

      {:error, :invalid, message} ->
        {:noreply, assign(socket, store_error: message)}
    end
  end

  def handle_event("save_store", _params, socket), do: {:noreply, assign(socket, editing: false)}

  # The setup box finished: the owner now has a brand.
  @impl true
  def handle_info(:setup_done, socket) do
    user = Udo.Repo.get!(Udo.Accounts.User, socket.assigns.current_user.id)

    {:noreply,
     socket
     |> assign(current_user: user, setup_claim: nil, claim_token: nil)
     |> assign_merchant(merchant(user))
     |> push_patch(to: ~p"/merchant")}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp steps_done(menu_done), do: 1 + if(menu_done, do: 1, else: 0)

  defp state_label(:waiting), do: "Waiting for approval"
  defp state_label(:approved), do: "Approved"
  defp state_label(:live), do: "Live"

  defp state_text(:waiting), do: "Jay will call you to approve your store. Meanwhile, send us your menu."
  defp state_text(:approved), do: "Approved. We'll turn you on when your menu is ready and drivers are in your area."
  defp state_text(:live), do: "You're live. Customers can order from you now."

  # Street and suite as the owner typed them (kept on their claim).
  defp owner_data(%{lead: %Udo.Lead{data: data}}, key), do: data[key]
  defp owner_data(_owner, _key), do: nil

  defp city_state_zip(%{location: %Udo.Brands.BrandLocation{} = l}),
    do: Udo.Brands.location_address(%{l | address: nil})

  defp city_state_zip(_owner), do: ""

  defp dollars(n) do
    n
    |> round()
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
    |> then(&("$" <> &1))
  end

  defp cents(n), do: :erlang.float_to_binary(n / 1, decimals: 2)

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.map_join(&String.first/1)
    |> String.slice(0, 2)
    |> String.upcase()
  end

  defp app_chip(:active), do: {"Active", "chip-good"}
  defp app_chip(:installed), do: {"Installed", "chip-warn"}
  defp app_chip(:invited), do: {"Not installed", "chip-idle"}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :done, steps_done(assigns.menu_done))

    ~H"""
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link
      rel="stylesheet"
      href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Figtree:wght@400;500;600;700&family=JetBrains+Mono:wght@400;600&display=swap"
    />
    <style>
      #merchant-page {
        --bg: #F3F5EF; --surface: #FFFFFF; --ink: #15211B; --muted: #5A6A61; --line: #D6DDD3;
        --accent: #1E6E47; --accent-fg: #FFFFFF; --accent-ink: #1E6E47; --hot: #D9482B; --good: #1E6E47;
        --paper: #FBFAF4; --tint: #E3EEE6; --warn: #FBEBC9; --warn-fg: #7A4A00;
      }
      [data-theme="dark"] #merchant-page {
        --bg: #101713; --surface: #18221C; --ink: #E8EEE9; --muted: #9AABA1; --line: #2C3A32;
        --accent: #4CC08A; --accent-fg: #0C1510; --accent-ink: #4CC08A; --hot: #FF7A5C; --good: #4CC08A;
        --paper: #1D2821; --tint: #1F3328; --warn: #3A2E14; --warn-fg: #F5C46B; color-scheme: dark;
      }
      #merchant-page { background: var(--bg); color: var(--ink); font-family: Figtree, ui-sans-serif, system-ui, sans-serif; font-size: 16px; }
      #merchant-page .gutter { padding-left: max(16px, env(safe-area-inset-left, 0px)); padding-right: max(16px, env(safe-area-inset-right, 0px)); }
      #merchant-page h1, #merchant-page h2, #merchant-page h3 { text-wrap: balance; }
      #merchant-page .tnum { font-variant-numeric: tabular-nums; }
      #merchant-page .ticket { background: var(--paper); border: 1px solid var(--line);
        -webkit-mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x;
        mask: radial-gradient(circle 7px at 50% 0, #0000 98%, #000) 50% 0 / 18px 100% repeat-x; }
      #merchant-page .perf { border-top: 2px dashed var(--line); }
      #merchant-page .chip { display: inline-flex; align-items: center; gap: .4rem; border-radius: 999px; padding: .2rem .65rem; font-size: .8rem; font-weight: 600; white-space: nowrap; }
      #merchant-page .chip-good { background: var(--tint); color: var(--accent-ink); }
      #merchant-page .chip-warn { background: var(--warn); color: var(--warn-fg); }
      #merchant-page .chip-idle { background: var(--bg); color: var(--muted); border: 1px solid var(--line); }
      #merchant-page .cta { transition: transform .15s ease, box-shadow .15s ease; box-shadow: 0 18px 36px -18px color-mix(in srgb, var(--accent) 70%, transparent); }
      #merchant-page .cta:hover { transform: translateY(-1px); box-shadow: 0 22px 40px -18px color-mix(in srgb, var(--accent) 80%, transparent); }
      #merchant-page .cta:hover .cta-arrow { transform: translateX(3px); }
      #merchant-page .cta-arrow { transition: transform .15s ease; }
      #merchant-page :focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
      @keyframes pulse-dot { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
      #merchant-page .live-dot { animation: pulse-dot 1.6s ease-in-out infinite; }
      @media (prefers-reduced-motion: reduce) { #merchant-page .live-dot { animation: none; } #merchant-page .cta, #merchant-page .cta-arrow { transition: none; } }
      #merchant-page .seg { flex: 1 1 0; height: 8px; border-radius: 999px; background: var(--line); }
      #merchant-page .seg.on { background: var(--accent); }
      #merchant-page .dot10 { aspect-ratio: 1; border-radius: 8px; background: var(--tint); max-width: 100%; }
      #merchant-page .dot10.on { background: var(--accent); }
      #merchant-page .preview-toggle[aria-pressed="true"] { background: var(--ink); color: var(--bg); border-color: var(--ink); }
    </style>

    <div id="merchant-page" phx-hook=".MerchantPage">
      <div class="gutter">
        <!-- Nav -->
        <header class="max-w-6xl mx-auto flex items-center justify-between gap-4 py-5">
          <div class="flex items-center gap-3">
            <.link navigate={~p"/"} class="font-o-display font-extrabold text-2xl tracking-tight"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></.link>
            <span class="font-o-mono text-[11px] uppercase tracking-[0.18em] text-o-muted border border-o-line rounded-full px-2.5 py-1">Merchant</span>
          </div>
          <nav class="flex items-center gap-3 sm:gap-5 text-sm" aria-label="Account">
            <.link navigate={~p"/contact"} class="hidden sm:inline text-o-muted hover:text-o-ink">Talk to Jay</.link>
            <button type="button" aria-label="Account menu" class="w-11 h-11 rounded-full bg-o-ink text-o-bg font-semibold text-sm">BP</button>
          </nav>
        </header>

        <main id="top" class="max-w-6xl mx-auto pb-16">
          <!-- Mockup banner with preview switches -->
          <div class="font-o-mono text-xs uppercase tracking-widest text-o-muted border border-dashed border-o-line rounded px-3 py-2 mb-6 flex flex-wrap items-center justify-between gap-3">
            <span>Mockup · names, counts and numbers are sample data</span>
            <span :if={@mode == :sample} class="flex flex-wrap items-center gap-2 normal-case tracking-normal">
              <span>Preview:</span>
              <button type="button" id="tEstimate" phx-click="toggle_estimate" class="preview-toggle rounded-full border border-o-line px-3 py-1" aria-pressed={to_string(@has_estimate)}>Savings calculated</button>
              <button type="button" id="tMenu" phx-click="toggle_menu" class="preview-toggle rounded-full border border-o-line px-3 py-1" aria-pressed={to_string(@menu_done)}>Menu uploaded</button>
            </span>
          </div>

          <!-- Where the owner is: waiting for Jay, approved (not live yet), or live -->
          <div :if={@state} id="ownerState" data-state={@state} role="status" class={["mb-6 rounded-2xl px-5 py-4 flex flex-wrap items-center gap-3", if(@state == :live, do: "bg-o-accent text-o-accentfg", else: "bg-o-tint")]}>
            <span class="chip chip-idle">{state_label(@state)}</span>
            <span class="font-semibold">{state_text(@state)}</span>
          </div>

          <!-- Hero -->
          <section class="grid lg:grid-cols-[1.25fr_1fr] gap-6 items-stretch">
            <div class="min-w-0 rounded-2xl bg-o-surface border border-o-line p-6 sm:p-9 flex flex-col gap-7 shadow-[0_18px_40px_-28px_rgba(0,0,0,.35)]">
              <div>
                <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-4 flex items-center gap-2">
                  <span class="live-dot inline-block w-2 h-2 rounded-full bg-o-hot"></span>Founding seat{if @mode == :sample, do: " #3"} · Zip {@store.zip}
                </p>
                <h1 class="font-o-display font-extrabold text-[2.6rem] sm:text-6xl leading-[1.02] tracking-tight">{@store.name}</h1>
                <p class="mt-3 flex items-center gap-2 text-lg text-o-muted">
                  <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s7-6.2 7-12a7 7 0 1 0-14 0c0 5.8 7 12 7 12z"/><circle cx="12" cy="10" r="2.5"/></svg>
                  {@store.address}
                </p>
              </div>

              <div class="flex flex-wrap gap-2">
                <span class="rounded-full bg-o-accent text-o-accentfg px-4 py-2 text-sm font-semibold">0% commission · locks for life</span>
                <span class="rounded-full border border-o-hot px-4 py-2 text-sm font-semibold text-o-hot">18 days left to lock your seat</span>
              </div>

              <div class="flex flex-wrap items-center gap-5">
                <a href="#" class="cta inline-flex items-center gap-5 rounded-full bg-o-accent text-o-accentfg pl-8 pr-2 py-2 min-h-[68px] font-o-display font-bold text-xl tracking-tight">
                  Access your store
                  <span class="cta-arrow w-12 h-12 rounded-full bg-o-surface text-o-accentink inline-flex items-center justify-center">
                    <svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="M13 6l6 6-6 6"/></svg>
                  </span>
                </a>
                <button :if={@mode == :owner} type="button" id="editStore" phx-click="edit_store" class="text-sm font-semibold text-o-muted hover:text-o-ink underline underline-offset-4">Edit store details</button>

              </div>

              <div class="pt-6 border-t border-o-line flex flex-col gap-3">
                <div class="flex flex-wrap items-baseline justify-between gap-2">
                  <div class="font-semibold"><span id="stepsDone" class="tnum">{@done}</span> of 4 steps done</div>
                  <div class="text-sm text-o-muted">Finish by Nov 1 to lock 0% for life</div>
                </div>
                <div class="flex gap-1.5" aria-hidden="true">
                  <div :for={i <- 0..3} class={["seg", i < @done && "on"]}></div>
                </div>
              </div>
            </div>

            <!-- Driver counter card -->
            <aside aria-label="Your driver card" class="min-w-0 rounded-3xl bg-o-accent text-o-accentfg p-6 sm:p-8 flex flex-col items-center text-center gap-5 shadow-[0_18px_40px_-20px_color-mix(in_srgb,var(--accent)_60%,transparent)]">
              <div>
                <div class="font-o-mono text-[11px] uppercase tracking-[0.2em] opacity-75">Your driver card</div>
                <div class="font-o-display font-extrabold text-2xl sm:text-3xl leading-tight mt-2">Point drivers at your counter here.</div>
              </div>
              <div :if={!@cards?} id="cardLocked" class="w-full max-w-[280px] rounded-2xl border border-dashed p-6 font-semibold" style="border-color: color-mix(in srgb, var(--accent-fg) 45%, transparent)">
                Your driver card unlocks once Jay approves your store.
              </div>
              <div :if={@cards?} class="w-full max-w-[240px] rounded-2xl bg-o-surface p-4 flex flex-col items-center gap-3">
                <div id="qr" role="img" aria-label={"QR code for the #{@store.name} driver link"} class="w-full aspect-square rounded-lg bg-white p-[6%] [&>svg]:w-full [&>svg]:h-full">{Phoenix.HTML.raw(@qr_svg)}</div>
                <div class="flex items-baseline gap-2 text-o-ink">
                  <span class="font-o-mono text-[11px] text-o-muted">CODE</span>
                  <span class="font-o-mono text-xl font-semibold tracking-[0.18em]">{@code}</span>
                </div>
              </div>
              <div :if={@cards?} class="font-o-mono text-sm opacity-90">{String.replace(@driver_url, ~r{^https?://}, "")}</div>
              <div :if={@cards?} class="w-full flex flex-wrap gap-2">
                <a id="cardPdf" href={~p"/merchant/card.pdf"} download class="flex-1 min-w-[140px] min-h-[48px] inline-flex items-center justify-center gap-2 rounded-full bg-o-surface text-o-accentink font-semibold">
                  <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11"/><path d="M7 10l5 5 5-5"/><path d="M5 20h14"/></svg>
                  Card (PDF)
                </a>
                <button type="button" data-copy={@driver_url} class="copy flex-1 min-w-[120px] min-h-[48px] inline-flex items-center justify-center gap-2 rounded-full border font-semibold" style="border-color: color-mix(in srgb, var(--accent-fg) 45%, transparent)">
                  <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V6a2 2 0 0 1 2-2h9"/></svg>
                  <span>Copy link</span>
                </button>
                <a id="slipsPdf" href={~p"/merchant/slips.pdf"} download class="w-full min-h-[48px] inline-flex items-center justify-center gap-2 rounded-full bg-o-surface text-o-accentink font-semibold">
                  <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11"/><path d="M7 10l5 5 5-5"/><path d="M5 20h14"/></svg>
                  Order direct slips (PDF)
                </a>
              </div>
              <div class="font-o-mono text-[11px] opacity-75">Drivers keep 100% of the delivery fee and tips</div>
            </aside>
          </section>

          <!-- Savings (from the /how calculator) -->
          <section id="savings" class="py-14" aria-labelledby="savings-h">
            <div :if={@has_estimate} id="savingsHas" class="grid md:grid-cols-[1fr_1.05fr] gap-10 items-center">
              <div class="min-w-0">
                <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Money waiting for you</p>
                <h2 id="savings-h" class="font-o-display font-extrabold tracking-tight leading-[0.95]">
                  <span class="block text-6xl sm:text-8xl tnum">{dollars(@savings.monthly)}</span>
                  <span class="block text-2xl sm:text-3xl font-bold text-o-muted mt-2">a month you keep instead of paying the big app.</span>
                </h2>
                <p class="mt-5 text-lg text-o-muted max-w-lg">That's <strong class="text-o-ink tnum">{dollars(@savings.yearly)}</strong> a year. Every month before your seat locks, the big app keeps it.</p>
                <div class="mt-5 inline-flex items-center gap-2 rounded-full bg-o-tint text-o-accentink px-4 py-2 text-sm font-semibold">
                  <svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12l5 5L20 7"/></svg>
                  <span><span class="tnum">{dollars(@savings.kept)}</span> already kept on your first 6 {@company} orders</span>
                </div>
              </div>

              <div class="ticket rounded-b-lg px-6 pt-8 pb-6 font-o-mono text-sm w-full max-w-md md:justify-self-end">
                <div class="text-center font-semibold tracking-widest">YOUR NUMBERS · {String.upcase(@store.name)}</div>
                <div class="text-center text-o-muted text-xs mt-1">Calculated {@saved.at} on How it works</div>
                <div class="perf my-4"></div>
                <div class="flex flex-col gap-2 tnum">
                  <div class="flex justify-between gap-4"><span>Delivery orders a day</span><span>{@saved.orders}</span></div>
                  <div class="flex justify-between gap-4"><span>Average order</span><span>${cents(@saved.avg)}</span></div>
                  <div class="flex justify-between gap-4"><span>Big app commission</span><span>{@saved.rate}%</span></div>
                  <div class="flex justify-between gap-4 text-o-muted"><span>Card processing</span><span>2.9% + 30¢</span></div>
                  <div class="flex justify-between gap-4 text-o-muted"><span>Your {@company} seat</span><span>0%</span></div>
                </div>
                <div class="perf my-4"></div>
                <div class="flex flex-col gap-1 tnum">
                  <div class="flex justify-between gap-4"><span>You keep per order</span><span class="text-o-good font-semibold">+${cents(@savings.per_order)}</span></div>
                  <div class="flex justify-between gap-4 font-semibold text-base"><span>Per month</span><span class="text-o-good">{dollars(@savings.monthly)}</span></div>
                </div>
                <div class="perf my-4"></div>
                <.link navigate={~p"/owner" <> "#do-the-math"} class="flex items-center justify-center gap-2 rounded-full border border-o-ink py-3 font-o-body font-semibold text-base hover:bg-o-ink hover:text-o-bg">
                  Recalculate on How it works
                  <svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="M13 6l6 6-6 6"/></svg>
                </.link>
                <p class="text-[11px] text-o-muted mt-3 text-center">Estimate only. A month is 365 ÷ 12 days.</p>
              </div>
            </div>

            <div :if={!@has_estimate} id="savingsEmpty" class="rounded-2xl bg-o-ink text-o-bg p-7 sm:p-10 flex flex-wrap items-center justify-between gap-6">
              <div class="min-w-0 max-w-xl">
                <p class="font-o-mono text-xs uppercase tracking-[0.18em] opacity-75 mb-3">Money waiting for you</p>
                <h2 id="savings-h" class="font-o-display font-extrabold text-3xl sm:text-5xl tracking-tight leading-[1.02]">How much are the big apps keeping?</h2>
                <p class="mt-4 text-lg opacity-80">Put in your own numbers. It takes 30 seconds, and your total shows up right here.</p>
              </div>
              <.link navigate={~p"/how" <> "#do-the-math"} class="cta inline-flex items-center gap-5 rounded-full bg-o-accent text-o-accentfg pl-7 pr-2 py-2 min-h-[64px] font-o-display font-bold text-lg">
                Calculate my savings
                <span class="cta-arrow w-12 h-12 rounded-full bg-o-surface text-o-accentink inline-flex items-center justify-center">
                  <svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="M13 6l6 6-6 6"/></svg>
                </span>
              </.link>
            </div>
          </section>

          <!-- Progress -->
          <section class="py-14 border-t border-o-line" aria-labelledby="progress-h">
            <p class="font-o-mono text-xs uppercase tracking-[0.18em] text-o-accentink mb-3">Your progress</p>
            <h2 id="progress-h" class="font-o-display font-bold text-3xl sm:text-4xl tracking-tight">Lock your founding seat.</h2>
            <p class="mt-3 text-o-muted max-w-xl">Finish all four within 30 days of claiming and your 0% is written into your contract for life.</p>

            <div class="mt-8 grid md:grid-cols-2 gap-4">
              <!-- 01 Menu -->
              <article class="min-w-0 rounded-2xl border border-o-line bg-o-surface p-6 flex flex-col gap-5 shadow-[0_2px_10px_-4px_rgba(27,23,20,.12)]">
                <div class="flex items-center justify-between gap-3">
                  <h3 class="flex items-center gap-3 font-semibold text-lg"><span class="font-o-mono text-xs text-o-muted">01</span>Menu</h3>
                  <span id="menuChip" class={["chip", if(@menu_done, do: "chip-good", else: "chip-warn")]}>{if @menu_done, do: "Done", else: "Not done"}</span>
                </div>
                <div :if={!@menu_done} id="menuTodo" class="flex flex-col gap-4">
                  <label for="menuFile" class="flex flex-col items-center justify-center gap-2 rounded-xl border-2 border-dashed border-o-line bg-o-bg px-4 py-7 text-center hover:border-o-accent">
                    <span class="w-12 h-12 rounded-full bg-o-accent text-o-accentfg inline-flex items-center justify-center">
                      <svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 16V5"/><path d="M7 10l5-5 5 5"/><path d="M5 20h14"/></svg>
                    </span>
                    <span class="font-semibold">Upload your menu</span>
                    <span class="text-sm text-o-muted" id="menuFileName">PDF or photos. We type it in for you.</span>
                    <input id="menuFile" type="file" accept=".pdf,image/*" multiple class="sr-only" />
                  </label>
                  <div class="flex items-center gap-3 text-xs text-o-muted"><span class="flex-1 border-t border-o-line"></span>or<span class="flex-1 border-t border-o-line"></span></div>
                  <form id="menuLinkForm" phx-submit="import_menu" class="flex flex-col gap-2">
                    <label for="menuLink" class="text-sm font-semibold">Paste your DoorDash or Uber Eats link</label>
                    <div class="flex gap-2">
                      <input id="menuLink" name="menu_link" type="url" required placeholder="https://www.doordash.com/store/…" class="min-w-0 flex-1 rounded-full border border-o-line bg-o-bg px-4 py-3 font-o-mono text-sm focus:outline-none focus:border-o-accent" />
                      <button class="rounded-full bg-o-accent text-o-accentfg px-5 font-semibold">Import</button>
                    </div>
                  </form>
                </div>
                <div :if={@menu_done && @mode == :owner} id="menuDone" class="flex flex-col gap-2">
                  <div class="font-o-display font-bold text-2xl">Menu received</div>
                  <div class="text-o-muted">Jay adds your menu at your in-store prices, then turns you on.</div>
                  <div :if={@menu_url} class="font-o-mono text-xs text-o-muted break-all">{@menu_url}</div>
                </div>
                <div :if={@menu_done && @mode != :owner} id="menuDone" class="flex flex-col gap-4">
                  <div>
                    <div class="font-o-display font-extrabold text-5xl tnum leading-none">42 items</div>
                    <div class="text-o-muted mt-2">Live on {@company} at your in-store prices</div>
                  </div>
                  <a href="#" class="self-start rounded-full border border-o-line px-5 py-2.5 font-semibold hover:border-o-accent">Edit menu</a>
                </div>
              </article>

              <!-- 02 Restaurants -->
              <article class="min-w-0 rounded-2xl border border-o-line bg-o-surface p-6 flex flex-col gap-5 shadow-[0_2px_10px_-4px_rgba(27,23,20,.12)]">
                <div class="flex items-center justify-between gap-3">
                  <h3 class="flex items-center gap-3 font-semibold text-lg"><span class="font-o-mono text-xs text-o-muted">02</span>Restaurants referred</h3>
                  <span class="chip chip-good">Done</span>
                </div>
                <div class="flex flex-wrap items-baseline gap-3">
                  <div class="font-o-display font-extrabold text-6xl leading-none tnum">{Enum.count(@restaurants, & &1.joined)}<span class="text-o-muted">/{length(@restaurants)}</span></div>
                  <div class="text-o-muted">invites accepted · your seat needs 1</div>
                </div>
                <ul class="flex flex-col">
                  <li :for={r <- @restaurants} class="flex items-center justify-between gap-3 py-3 border-t border-o-line">
                    <span class="font-medium">{r.name}</span>
                    <span class={["chip", if(r.joined, do: "chip-good", else: "chip-idle")]}>{if r.joined, do: "Joined", else: "Invited"}</span>
                  </li>
                </ul>
                <div class="rounded-xl bg-o-tint p-4 flex flex-col gap-3">
                  <div class="text-sm"><strong>2 more joins</strong> make you zone leader: our best deal for life and a direct line to Jay.</div>
                  <div :if={!@cards?} id="inviteLocked" class="text-sm text-o-muted">Your invite link unlocks once Jay approves your store.</div>
                  <div :if={@cards?} class="flex gap-2">
                    <label for="inviteLink" class="sr-only">Your invite link</label>
                    <input id="inviteLink" readonly value={String.replace(@invite_url, ~r{^https?://}, "")} class="min-w-0 flex-1 rounded-full border border-o-line bg-o-surface px-4 py-2 font-o-mono text-xs" />
                    <button type="button" data-copy={@invite_url} class="copy rounded-full bg-o-accent text-o-accentfg px-4 text-sm font-semibold min-h-[44px]"><span>Copy</span></button>
                  </div>
                </div>
              </article>

              <!-- 03 Drivers -->
              <article class="min-w-0 rounded-2xl border border-o-line bg-o-surface p-6 flex flex-col gap-5 shadow-[0_2px_10px_-4px_rgba(27,23,20,.12)] md:col-span-2">
                <div class="flex flex-wrap items-center justify-between gap-3">
                  <h3 class="flex items-center gap-3 font-semibold text-lg"><span class="font-o-mono text-xs text-o-muted">03</span>Drivers referred</h3>
                  <span class="chip chip-warn">3 of 5 active</span>
                </div>
                <div class="grid grid-cols-3 gap-3">
                  <div class="rounded-xl bg-o-bg border border-o-line p-4">
                    <div class="font-o-display font-extrabold text-4xl tnum leading-none">7</div>
                    <div class="text-sm text-o-muted mt-2">Referred</div>
                  </div>
                  <div class="rounded-xl bg-o-bg border border-o-line p-4">
                    <div class="font-o-display font-extrabold text-4xl tnum leading-none">5</div>
                    <div class="text-sm text-o-muted mt-2">Installed the app</div>
                  </div>
                  <div class="rounded-xl bg-o-accent text-o-accentfg p-4">
                    <div class="font-o-display font-extrabold text-4xl tnum leading-none">3</div>
                    <div class="text-sm mt-2 opacity-85">Delivering · need 5</div>
                  </div>
                </div>
                <div class="overflow-x-auto">
                  <table class="w-full min-w-[520px] text-sm">
                    <thead>
                      <tr class="text-left text-o-muted">
                        <th scope="col" class="font-medium pb-2">Driver</th>
                        <th scope="col" class="font-medium pb-2">App</th>
                        <th scope="col" class="font-medium pb-2 text-right">Deliveries</th>
                        <th scope="col" class="pb-2"><span class="sr-only">Action</span></th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr :for={d <- @drivers}>
                        <td class="py-3 border-t border-o-line">
                          <span class="flex items-center gap-3">
                            <span aria-hidden="true" class={["w-9 h-9 rounded-full inline-flex items-center justify-center text-xs font-semibold", if(d.app == :active, do: "bg-o-accent text-o-accentfg", else: "bg-o-tint text-o-accentink")]}>{initials(d.name)}</span>
                            <span class="font-medium">{d.name}</span>
                          </span>
                        </td>
                        <td class="py-3 border-t border-o-line">
                          <% {label, cls} = app_chip(d.app) %>
                          <span class={["chip", cls]}>{label}</span>
                        </td>
                        <td class="py-3 border-t border-o-line text-right font-o-mono tnum">{d.deliveries || "—"}</td>
                        <td class="py-3 pl-4 border-t border-o-line text-right whitespace-nowrap w-px">
                          <%= if d.app != :active do %>
                            <% sent = MapSet.member?(@reminded, d.name) %>
                            <button type="button" phx-click="remind" phx-value-name={d.name} disabled={sent} class={["rounded-full border border-o-line px-3 py-1.5 text-xs font-semibold hover:border-o-accent", sent && "opacity-60"]}>
                              {if sent, do: "Reminder sent", else: "Send reminder"}
                            </button>
                          <% end %>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
                <p class="text-sm text-o-muted">Active means at least 1 delivery in the last 14 days. Drivers you refer get first pick of your orders.
                  If a driver scans more than one restaurant's card, the last scan before they start driving counts.</p>
              </article>

              <!-- 04 Deliveries -->
              <article class="min-w-0 rounded-2xl border border-o-line bg-o-surface p-6 flex flex-col gap-5 shadow-[0_2px_10px_-4px_rgba(27,23,20,.12)] md:col-span-2">
                <div class="flex items-center justify-between gap-3">
                  <h3 class="flex items-center gap-3 font-semibold text-lg"><span class="font-o-mono text-xs text-o-muted">04</span>First 10 deliveries</h3>
                  <span class="chip chip-warn">In progress</span>
                </div>
                <div class="flex flex-wrap items-center gap-6">
                  <div class="font-o-display font-extrabold text-6xl leading-none tnum">6<span class="text-o-muted">/10</span></div>
                  <div class="grid grid-cols-10 gap-1.5 flex-1 min-w-[240px] max-w-xl" aria-hidden="true">
                    <div :for={i <- 0..9} class={["dot10", i < 6 && "on"]}></div>
                  </div>
                </div>
                <p class="text-o-muted">4 more and this step is done.</p>
              </article>
            </div>
          </section>
          <!-- Edit store details (owner only). The code is shown, never edited: it's on printed cards. -->
          <div
            :if={@editing}
            id="storeModal"
            class="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
            phx-window-keydown="cancel_edit"
            phx-key="escape"
          >
            <form id="storeForm" phx-submit="save_store" role="dialog" aria-modal="true" aria-labelledby="storeTitle" class="w-full max-w-md max-h-[90vh] overflow-y-auto rounded-2xl bg-o-surface text-o-ink border border-o-line p-6 sm:p-7 flex flex-col gap-4 shadow-xl">
              <h2 id="storeTitle" class="font-o-display font-bold text-2xl tracking-tight">Edit store details</h2>

              <div>
                <label for="storeName" class="text-sm font-semibold">Restaurant name</label>
                <input :if={!@confirmed?} id="storeName" name="name" required maxlength="60" value={@store.name} class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 focus:outline-none focus:border-o-accent" />
                <div :if={@confirmed?} id="storeName" class="mt-1 rounded-lg border border-o-line bg-o-bg px-3 py-2.5 text-o-muted">{@store.name}</div>
                <p :if={@confirmed?} class="mt-1 text-xs text-o-muted">Jay approved this name. <.link navigate={~p"/contact"} class="underline">Talk to Jay</.link> to change it.</p>
              </div>

              <div class="grid grid-cols-[1fr_7rem] gap-3">
                <div class="min-w-0">
                  <label for="storeStreet" class="text-sm font-semibold">Street address</label>
                  <input id="storeStreet" name="street" maxlength="120" value={owner_data(@owner, "street")} placeholder="412 H St NE" autocomplete="address-line1" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 focus:outline-none focus:border-o-accent" />
                </div>
                <div>
                  <label for="storeSuite" class="text-sm font-semibold">Suite</label>
                  <input id="storeSuite" name="suite" maxlength="30" value={owner_data(@owner, "suite")} placeholder="Optional" autocomplete="address-line2" class="mt-1 w-full rounded-lg border border-o-line bg-o-bg px-3 py-2.5 focus:outline-none focus:border-o-accent" />
                </div>
              </div>
              <p class="-mt-2 text-xs text-o-muted">
                City, state and zip are saved: {city_state_zip(@owner)}.
              </p>

              <div :if={@confirmed?}>
                <div class="text-sm font-semibold">Referral code</div>
                <div class="mt-1 flex gap-2">
                  <span id="storeCode" class="flex-1 rounded-lg border border-o-line bg-o-bg px-3 py-2.5 font-o-mono tracking-[0.18em]">{@code}</span>
                  <button type="button" data-copy={@code} class="copy rounded-lg border border-o-line px-4 text-sm font-semibold"><span>Copy</span></button>
                </div>
                <p class="mt-1 text-xs text-o-muted">Your code is printed on your cards, so it doesn't change here. Jay can change it if needed.</p>
              </div>

              <p :if={@store_error} id="storeError" role="alert" class="text-sm font-semibold text-o-hot">{@store_error}</p>

              <div class="flex gap-2 pt-1">
                <button class="flex-1 rounded-full bg-o-accent text-o-accentfg py-3 font-semibold" phx-disable-with="Saving…">Save</button>
                <button type="button" phx-click="cancel_edit" class="flex-1 rounded-full border border-o-line py-3 font-semibold">Cancel</button>
              </div>
            </form>
          </div>
        </main>

        <.live_component
          :if={@setup_claim}
          module={UdoWeb.MerchantSetupComponent}
          id="merchant-setup"
          lead={@setup_claim}
          token={@claim_token}
          current_user={@current_user}
        />

        <footer class="max-w-6xl mx-auto py-10 text-sm text-o-muted border-t border-o-line flex flex-wrap justify-between gap-3">
          <span class="font-o-display font-bold text-o-ink"><UdoWeb.HeaderComponent.logo first_class="text-o-accentink" rest_class="" /></span>
          <span>Questions? Jay usually calls within minutes.</span>
          <.link navigate={~p"/merchant-terms"} class="hover:text-o-ink">Merchant terms</.link>
        </footer>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".MerchantPage">
      export default {
        mounted() {
          const root = this.el;
          const hook = this;

          // ---- Copy buttons (event delegation, so re-rendered buttons keep working) ----
          root.addEventListener('click', (e) => {
            const b = e.target.closest('.copy');
            if (!b) return;
            const label = b.querySelector('span:last-child') || b;
            const old = label.textContent;
            const done = () => { label.textContent = 'Copied'; setTimeout(() => label.textContent = old, 1600); };
            try {
              navigator.clipboard.writeText(b.dataset.copy).then(done, () => { label.textContent = b.dataset.copy; });
            } catch { label.textContent = b.dataset.copy; }
          });

          // ---- Menu upload (mockup: shows the file name, then flips the step to done) ----
          root.addEventListener('change', (e) => {
            if (e.target.id !== 'menuFile') return;
            const files = e.target.files, n = files.length;
            if (!n) return;
            const name = root.querySelector('#menuFileName');
            if (name) name.textContent = n === 1 ? files[0].name : n + ' files';
            setTimeout(() => hook.pushEvent('menu_uploaded', {}), 700);
          });
        }
      }
    </script>
    """
  end
end
