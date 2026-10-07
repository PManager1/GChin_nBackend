// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/udo"
import topbar from "../vendor/topbar"
import {StripePayment} from "./hooks/stripe_payment"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")




// Define your custom hooks here
let Hooks = {};

Hooks.StripePayment = StripePayment;

Hooks.PhoneMask = {
  mounted() {
    this.el.addEventListener("input", (e) => {
      let value = e.target.value.replace(/\D/g, "").substring(0, 10);
      let formatted = "";

      if (value.length > 6) {
        formatted = `${value.slice(0, 3)}-${value.slice(3, 6)}-${value.slice(6)}`;
      } else if (value.length > 3) {
        formatted = `${value.slice(0, 3)}-${value.slice(3)}`;
      } else {
        formatted = value;
      }

      e.target.value = formatted;

      const errorMsg = document.getElementById("phone-error-msg");
      if (errorMsg) {
        if (value.length > 0 && value.length < 10) {
          errorMsg.classList.remove("hidden");
          this.el.classList.add("border-orange-500");
          this.el.classList.remove("border-gray-300");
        } else {
          errorMsg.classList.add("hidden");
          this.el.classList.remove("border-orange-500");
          this.el.classList.add("border-gray-300");
        }
      }
    });
  }
};


// 6-box OTP input: auto-advances on each digit, backspace goes back, paste/autofill fills all boxes.
// Writes the joined code into the hidden input[name=otp] and enables the submit button when complete.
Hooks.OtpInput = {
  mounted() {
    this.boxes = Array.from(this.el.querySelectorAll("[data-otp-box]"))
    this.hidden = this.el.querySelector("input[name=otp]")
    this.submit = this.el.querySelector("button[type=submit]")

    this.boxes.forEach((box, i) => {
      box.addEventListener("focus", () => box.select())
      box.addEventListener("click", () => box.select())

      box.addEventListener("input", (e) => {
        const digits = box.value.replace(/\D/g, "")

        if (digits.length === 0) {
          box.value = ""
        } else if (digits.length === 1 || (e.data && /^\d$/.test(e.data))) {
          // Single digit typed (possibly over an existing one) -> keep the new digit and advance
          box.value = e.data && /^\d$/.test(e.data) ? e.data : digits
          this.focusBox(i + 1)
        } else {
          // Several digits at once (SMS autofill / fast input) -> spread from this box onward
          this.fill(digits, i)
        }
        this.sync()
      })

      box.addEventListener("keydown", (e) => {
        if (e.key === "Backspace" && !box.value && i > 0) {
          e.preventDefault()
          this.boxes[i - 1].value = ""
          this.focusBox(i - 1)
          this.sync()
        } else if (e.key === "ArrowLeft") {
          e.preventDefault()
          this.focusBox(i - 1)
        } else if (e.key === "ArrowRight") {
          e.preventDefault()
          this.focusBox(i + 1)
        } else if (e.key === "Enter" && !this.isComplete()) {
          e.preventDefault()
        }
      })

      box.addEventListener("paste", (e) => {
        e.preventDefault()
        const pasted = (e.clipboardData?.getData("text") || "").replace(/\D/g, "").slice(0, 6)
        if (!pasted) return
        this.boxes.forEach(b => (b.value = ""))
        this.fill(pasted, 0)
        this.sync()
      })
    })

    this.handleEvent("otp-reset", () => {
      this.boxes.forEach(b => (b.value = ""))
      this.sync()
      this.focusBox(0)
    })

    this.sync()
    setTimeout(() => this.focusBox(0), 50)
  },
  fill(digits, start) {
    for (let j = 0; j < digits.length && start + j < this.boxes.length; j++) {
      this.boxes[start + j].value = digits[j]
    }
    const nextEmpty = this.boxes.findIndex(b => !b.value)
    this.focusBox(nextEmpty === -1 ? this.boxes.length - 1 : nextEmpty)
  },
  focusBox(i) {
    if (i < 0 || i >= this.boxes.length) return
    this.boxes[i].focus()
    this.boxes[i].select()
  },
  code() { return this.boxes.map(b => b.value).join("") },
  isComplete() { return /^\d{6}$/.test(this.code()) },
  sync() {
    if (this.hidden) this.hidden.value = this.code()
    if (this.submit) this.submit.disabled = !this.isComplete()
  }
}

Hooks.AisleScroller = {
  mounted() {
    this.row = this.el.querySelector("[data-row]")
    this.prev = this.el.querySelector("[data-prev]")
    this.next = this.el.querySelector("[data-next]")
    this.controls = this.el.querySelector("[data-controls]")

    this.prev.addEventListener("click", () => this.scroll(-1))
    this.next.addEventListener("click", () => this.scroll(1))

    this.update = () => {
      const max = this.row.scrollWidth - this.row.clientWidth
      this.controls.classList.toggle("invisible", max <= 1) // hide arrows if nothing to scroll
      this.prev.disabled = this.row.scrollLeft <= 1
      this.next.disabled = this.row.scrollLeft >= max - 1
    }

    this.row.addEventListener("scroll", this.update, { passive: true })
    window.addEventListener("resize", this.update)
    this.update()
  },
  updated() { this.update() },
  destroyed() { window.removeEventListener("resize", this.update) },
  scroll(dir) {
    this.row.scrollBy({ left: dir * this.row.clientWidth * 0.9, behavior: "smooth" })
  }
}








const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, ...Hooks},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

