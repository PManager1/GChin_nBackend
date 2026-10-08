// Card entry for web checkout (Stripe Payment Element). Used by CheckoutLive.
//
// The server creates the hold (manual-capture PaymentIntent, cards only) and
// renders this element with its client secret. On "stripe:confirm" we confirm
// in Stripe's own frame: 3-D Secure opens as a modal, so the page stays put
// (redirect: "if_required"). If a bank ever does redirect, it comes back to
// /checkout/complete, which finishes placing the order.

let stripeJs = null

function loadStripe() {
  if (window.Stripe) return Promise.resolve(window.Stripe)
  if (!stripeJs) {
    stripeJs = new Promise((resolve, reject) => {
      const script = document.createElement("script")
      script.src = "https://js.stripe.com/v3/"
      script.onload = () => resolve(window.Stripe)
      script.onerror = () => { stripeJs = null; reject(new Error("Couldn't load Stripe")) }
      document.head.appendChild(script)
    })
  }
  return stripeJs
}

export const StripePayment = {
  async mounted() {
    this.handleEvent("stripe:confirm", () => this.confirm())

    // email/phone come from the account (CheckoutLive.stripe_prefill/1) so Link doesn't ask every order.
    const {publishableKey, clientSecret, email, phone} = this.el.dataset
    try {
      const Stripe = await loadStripe()
      this.stripe = Stripe(publishableKey)
      this.elements = this.stripe.elements({clientSecret, appearance: {theme: "stripe"}})
      this.elements.create("payment", {
        layout: "tabs",
        defaultValues: {billingDetails: {email: email || "", phone: phone || ""}},
      }).mount(this.el.querySelector("[data-payment-element]"))
    } catch (e) {
      this.pushEvent("payment_failed", {message: "Couldn't load the card form. Check your connection and try again."})
    }
  },

  async confirm() {
    if (!this.stripe || !this.elements) {
      this.pushEvent("payment_failed", {message: "The card form isn't ready yet. Try again in a moment."})
      return
    }

    const {error, paymentIntent} = await this.stripe.confirmPayment({
      elements: this.elements,
      redirect: "if_required",
      confirmParams: {return_url: this.el.dataset.returnUrl},
    })

    if (error) {
      this.pushEvent("payment_failed", {message: error.message || "Your card wasn't authorized."})
    } else if (paymentIntent && paymentIntent.status === "requires_capture") {
      this.pushEvent("payment_confirmed", {payment_intent_id: paymentIntent.id})
    } else {
      this.pushEvent("payment_failed", {message: "Your card wasn't authorized. Try again or use another card."})
    }
  },
}
