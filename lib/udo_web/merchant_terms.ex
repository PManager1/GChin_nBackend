defmodule UdoWeb.MerchantTerms do
  @moduledoc """
  The merchant terms: one text, shown on /merchant-terms, in the /claimstore popup and in the
  /merchant setup box, where the owner agrees to them. The lead saves which version was agreed
  to, and when (Udo.Brands.create_owner_brand/3).

  Change the text → bump @version and @updated. "draft" until a lawyer has checked the text;
  the checked text becomes "v1". Company name and contact email come from /a/sitesettings.
  The values below are still open: while one is nil the text uses neutral wording instead of
  showing a blank.
  """
  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: UdoWeb.Endpoint, router: UdoWeb.Router

  @version "draft"
  @updated "October 14, 2026"
  @legal_entity nil
  @state nil
  @address nil
  @payout_schedule nil
  @reserve_pct nil

  def version, do: @version
  def updated, do: @updated

  @doc "The terms text. Every place that shows the terms renders this, so they can't differ."
  def terms(assigns) do
    assigns =
      assign(assigns,
        company: Udo.SiteVariables.company_name(),
        email: Udo.SiteVariables.contact()["contact_email"],
        entity: @legal_entity,
        state: @state,
        address: @address,
        payout_schedule: @payout_schedule,
        reserve_pct: @reserve_pct
      )

    ~H"""
    <div class="grid gap-4 text-sm leading-relaxed [&_h3]:font-semibold [&_h3]:text-base [&_h3]:mt-2 [&_ul]:list-disc [&_ul]:pl-5 [&_ul]:grid [&_ul]:gap-2">
      <h3>1. About These Terms</h3>
      <p>
        These Merchant Terms of Service (the "Terms") form a binding agreement between you, the
        restaurant or store owner ("Merchant" or "you"), and {if @entity,
          do: "#{@entity}, doing business as #{@company}",
          else: @company} ("the Company", "we" or "us").
      </p>
      <p>
        You accept these Terms when you check the box while setting up your store or when you begin
        using our services, whichever happens first. If you accept on behalf of a business, you
        confirm that you are authorized to bind that business.
      </p>
      <div class="rounded-xl bg-o-tint px-4 py-3">
        <p class="font-semibold">Summary</p>
        <ul class="mt-2">
          <li>You pay 0% commission. Our fee will never exceed $1.00 per Order.</li>
          <li>Customers pay us a small service fee. We process all card payments.</li>
          <li>You pay the card processing fees on your Orders and any chargebacks.</li>
          <li>You are responsible for your food: quality, safety, allergens and Order accuracy.</li>
          <li>
            Customers who order through the Platform are our customers. We do not share their contact details.
          </li>
          <li>Either party may end this agreement at any time.</li>
        </ul>
        <p class="mt-2 text-xs text-o-muted">
          This summary is provided for convenience only. The full Terms below govern.
        </p>
      </div>

      <h3>2. Our Relationship</h3>
      <p>
        We provide a technology platform that allows customers to order from you and allows
        independent drivers to deliver those orders.
      </p>
      <ul>
        <li>
          <strong>Independent business.</strong> You operate your own business and set your own
          menu, prices and hours. We do not control how you prepare food or run your kitchen.
        </li>
        <li>
          <strong>No partnership.</strong> These Terms do not create a partnership, joint venture,
          employment or agency relationship. Neither party may enter into any agreement or make any
          commitment on behalf of the other.
        </li>
        <li>
          <strong>Independent drivers.</strong> Drivers who deliver your Orders are independent
          contractors. They are not your employees or ours.
        </li>
        <li>
          <strong>Definitions.</strong> "Order" means a customer order placed through our apps or
          website. "Platform" means our apps, websites and tools. "Customer" means a person who
          places an Order through the Platform.
        </li>
      </ul>

      <h3>3. Fees</h3>
      <p>
        You pay 0% commission on your food sales. Our platform fee to you will never exceed $1.00
        per Order.
      </p>
      <ul>
        <li>
          <strong>Your fee.</strong> Your current per-Order fee is shown in your account. It starts
          at $0.00 unless we agree otherwise in writing.
        </li>
        <li>
          <strong>Founding Merchants.</strong> If you hold a Founding seat, your fee remains at the
          rate locked for that seat for as long as you hold it (see Section 8).
        </li>
        <li>
          <strong>Customer fees.</strong> Customers pay us a service fee (currently $1.00 per
          Order) and may also pay delivery fees, tips and taxes. These amounts belong to us or to
          the driver, not to you.
        </li>
        <li>
          <strong>Fee changes.</strong> We will give you at least 30 days' notice before changing
          your fee. No change will exceed the $1.00 cap or affect a Founding seat's locked rate.
        </li>
        <li>
          <strong>Menu prices.</strong> You set your menu prices. We ask that they match your
          in-store prices.
        </li>
      </ul>

      <h3>4. Payments, Card Fees and Payouts</h3>
      <p>
        We collect all customer payments for Platform Orders on your behalf through our payment
        processor (currently Stripe). You may not take card payments for Platform Orders directly.
      </p>
      <ul>
        <li>
          <strong>Card processing fees.</strong> You pay the card processing fees on the full
          amount of each Order. These fees are deducted from your payout.
        </li>
        <li>
          <strong>Chargebacks.</strong> If a customer disputes a charge with their bank, you are
          responsible for the disputed amount and any related fee. We will send you the details and
          help you respond.
        </li>
        <li>
          <strong>Refunds.</strong> If an Order is incorrect, incomplete, late due to your delay or
          unsafe to eat, we may refund the customer and deduct the refund from your payout.
        </li>
        <li>
          <strong>Reserve.</strong> {if @reserve_pct,
            do: "We hold back #{@reserve_pct}% of each payout",
            else: "We may hold back a portion of each payout, as shown in your account,"} as a reserve to cover refunds and chargebacks. We release any reserve that is not needed
          after 90 days, or when this agreement ends.
        </li>
        <li>
          <strong>Payouts.</strong>
          We pay you your food sales, less card processing fees, refunds,
          chargebacks, your per-Order fee and any reserve, {@payout_schedule ||
            "on the schedule shown in your account"}.
          We may deduct any amount you owe us from future payouts.
        </li>
        <li>
          <strong>Taxes.</strong> You are responsible for your own income taxes. Sales tax on
          Orders is handled as required by the law where the Order takes place. Where the law
          requires us to collect it, we will; otherwise, you are responsible for it.
        </li>
      </ul>

      <h3>5. Your Food and Your Orders</h3>
      <p>
        Because you pay little or nothing to use the Platform, you are responsible for your food
        and for your part of each Order.
      </p>
      <ul>
        <li>
          <strong>Menu accuracy.</strong> Keep your menu, prices, photos, hours and item
          availability accurate, and mark items as unavailable promptly.
        </li>
        <li>
          <strong>Food safety.</strong> Comply with all food-safety and health laws, and maintain
          all licenses and permits your business requires.
        </li>
        <li>
          <strong>Allergens.</strong> List allergens and ingredients accurately where the law
          requires it or a customer requests it.
        </li>
        <li>
          <strong>Packaging.</strong> Pack food so it travels safely, and seal bags and containers
          so that any tampering is visible.
        </li>
        <li>
          <strong>Order accuracy.</strong> Have Orders ready on time and complete. If an Order is
          incorrect, incomplete, cold because it was waiting on you, or unsafe, you bear the cost of
          the refund or replacement.
        </li>
        <li>
          <strong>Restricted items.</strong> Alcohol, tobacco, cannabis and other age-restricted
          items may not be sold through the Platform without our prior written approval.
        </li>
      </ul>

      <h3>6. Drivers and Delivery</h3>
      <p>
        We assign drivers to Orders and set driver pay. Drivers are independent and are not
        employed by you or by us.
      </p>
      <ul>
        <li>
          <strong>Handoff.</strong> Release each Order only to the driver shown in the app. Once
          the driver collects the Order, the delivery is a matter between the driver, the customer
          and us.
        </li>
        <li>
          <strong>Driver concerns.</strong> Report any driver who is rude, unsafe or repeatedly
          causes problems. On your request, we will stop assigning that driver to your store.
        </li>
        <li>
          <strong>Our review.</strong> We investigate driver complaints independently and may warn
          or remove a driver after repeated issues. These decisions are ours alone.
        </li>
        <li>
          <strong>Fair treatment.</strong> Do not keep drivers waiting without reason, and do not
          ask them to perform tasks outside the delivery.
        </li>
      </ul>

      <h3>7. Customers and Customer Data</h3>
      <p>
        Customers who order through the Platform are customers of the Company. Their accounts and
        contact details belong to us.
      </p>
      <ul>
        <li>
          <strong>Information you receive.</strong> Only what you need to prepare the Order, such
          as the items, special instructions and a first name or order number.
        </li>
        <li>
          <strong>Information you do not receive.</strong> Customer phone numbers, email addresses
          or home addresses, unless required by law.
        </li>
        <li>
          <strong>No solicitation.</strong> You may not use Order information to contact, market
          to, or redirect Platform customers to another service.
        </li>
        <li>
          <strong>Your existing customers.</strong> Customers who order from you directly (in
          store, by phone or through your own website) remain your customers. These Terms do not
          change that.
        </li>
        <li>
          <strong>Privacy.</strong>
          We handle customer data as described in our <.link
            href={~p"/legal/privacy-policy"}
            class="font-semibold text-o-accent underline"
          >Privacy Policy</.link>.
        </li>
      </ul>

      <h3>8. Founding Merchant Program</h3>
      <p>
        A Founding seat locks in a low per-Order fee for as long as you hold the seat. You keep the
        seat by helping grow the network in your area.
      </p>
      <ul>
        <li>
          <strong>Locked rate.</strong> Your rate is shown in your account when you claim the seat.
          Earlier seats in an area receive lower rates. No seat will ever exceed $1.00 per Order.
        </li>
        <li>
          <strong>Area.</strong> Either a zip code or a 2-mile radius around your store, as we set
          for your seat.
        </li>
        <li>
          <strong>Requirements.</strong> You agree to keep at least 5 active drivers on the
          Platform whom you referred, and to refer the number of other restaurant owners who join
          that is shown in your account. Referrals of owners located farther away may count double,
          as shown in your account.
        </li>
        <li>
          <strong>Referral tracking.</strong> Referrals are tracked through your referral link or
          code. We determine whether a referral qualifies.
        </li>
        <li>
          <strong>Loss of seat.</strong> If you do not meet these requirements, we will notify you
          and give you 30 days to correct it. If it is not corrected, your seat ends and you move to
          our standard fee, which will never exceed $1.00 per Order.
        </li>
        <li>
          <strong>Non-transferable.</strong> A Founding seat belongs to your business at that
          location and may not be sold or transferred without our written consent.
        </li>
      </ul>

      <h3>9. Names, Logos and Conduct</h3>
      <p>
        You grant us permission to display your business name, logo, menu and photos on the
        Platform and in our marketing for the duration of this agreement.
      </p>
      <ul>
        <li>
          <strong>Your content.</strong> You confirm that you own, or have the right to use, the
          photos, logos and text you provide to us.
        </li>
        <li>
          <strong>Our brand.</strong> You may state that you are "on {@company}" and use the
          stickers, bag inserts and materials we provide. You may not alter our logo or suggest that
          we are partners in or owners of your business.
        </li>
        <li>
          <strong>Our Platform.</strong> The Platform, its software and its data belong to us. You
          may not copy it, extract data from it, or attempt to circumvent how it works.
        </li>
        <li>
          <strong>Honest use.</strong> Fake Orders, fake reviews and any unlawful use of the
          Platform are prohibited.
        </li>
      </ul>

      <h3>10. Responsibility and Limitation of Liability</h3>
      <p>
        Each party is responsible for its own part. You are responsible for claims relating to your
        food; we are responsible for claims relating to our Platform.
      </p>
      <ul>
        <li>
          <strong>Indemnity.</strong> If a third party brings a claim against us arising from your
          food, your business, or your breach of these Terms or the law, you will cover our
          resulting costs. This includes foodborne illness, allergic reactions and inaccurate menu
          information.
        </li>
        <li>
          <strong>Insurance.</strong> You will maintain general liability insurance, including
          product and food liability coverage, appropriate for a restaurant business, and provide
          proof on request.
        </li>
        <li>
          <strong>Platform provided "as is".</strong> We work to keep the Platform running reliably,
          but we do not guarantee that it will be free of errors or interruptions.
        </li>
        <li>
          <strong>Limitation of liability.</strong> To the extent permitted by law, we are not
          liable for lost profits or indirect losses. Our total liability to you is limited to the
          greater of the fees you paid us in the 12 months before the claim, or $100.
        </li>
      </ul>

      <h3>11. Termination and Changes</h3>
      <p>
        You may stop using the Platform at any time. We may end this agreement or suspend your
        account at any time, with or without cause.
      </p>
      <ul>
        <li>
          <strong>How to terminate.</strong>
          Notify us in writing at <.terms_contact email={@email} />.
          We will stop sending you Orders within 2 business days.
        </li>
        <li>
          <strong>Immediate suspension.</strong> We may suspend your account immediately for
          food-safety issues, fraud, repeated complaints or unlawful activity.
        </li>
        <li>
          <strong>After termination.</strong> You will complete any Orders already accepted. We will
          pay what we owe you, less any amounts you owe us. Sections 4 (as to amounts owed), 7, 9,
          10 and 12 survive termination.
        </li>
        <li>
          <strong>Changes to these Terms.</strong> We may update these Terms. We will post the new
          version with a new version number and date and notify you at least 30 days before it
          takes effect. Continued use of the Platform after that date means you accept the new
          version.
        </li>
        <li>
          <strong>Records.</strong> We keep a record of which version of these Terms you accepted
          and when.
        </li>
      </ul>

      <h3>12. Disputes and General Terms</h3>
      <p>
        If a disagreement arises, we will first try to resolve it informally. {@state &&
          "These Terms are governed by the laws of the State of #{@state}."}
      </p>
      <ul>
        <li>
          <strong>Informal resolution.</strong> Email us at <.terms_contact email={@email} /> with
          a description of the issue. Both parties will work in good faith to resolve it within 30
          days.
        </li>
        <li>
          <strong>Entire agreement.</strong> These Terms, together with any written agreement
          between us, are the entire agreement between the parties.
        </li>
        <li>
          <strong>Severability.</strong> If any part of these Terms is found invalid, the remainder
          stays in effect.
        </li>
        <li>
          <strong>No waiver.</strong> Our failure to enforce a provision does not waive our right
          to enforce it later.
        </li>
        <li>
          <strong>Assignment.</strong> You may not transfer this agreement without our consent. We
          may transfer it in connection with a sale, merger or renaming of our company.
        </li>
        <li>
          <strong>Notices.</strong> We send notices to the email address on your account. You may
          send notices to <.terms_contact email={@email} />{@address && " or to #{@address}"}.
        </li>
      </ul>

      <p class="border-t border-o-line pt-4 text-o-muted">
        Contact: {@company}{@address && " · #{@address}"} · <.terms_contact email={@email} />
      </p>
    </div>
    """
  end

  # The contact email from /a/sitesettings, or the Contact page while none is set.
  attr :email, :string, default: nil

  defp terms_contact(%{email: nil} = assigns) do
    ~H"""
    <.link navigate={~p"/contact"} class="font-semibold text-o-accent underline">our Contact page</.link>
    """
  end

  defp terms_contact(assigns) do
    ~H"""
    <a href={"mailto:#{@email}"} class="font-semibold text-o-accent underline">{@email}</a>
    """
  end
end
