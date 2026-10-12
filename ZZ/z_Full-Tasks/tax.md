What you have to do for each new state (the checklist)
Register with that state’s tax office as a marketplace facilitator, before you take orders there.
Add the registration in Stripe. Remember: without it, Stripe charges $0 tax in that state.
Check for extra fees like DC’s new 20-cent delivery fee. Stripe already handles Colorado and Minnesota. For anything new, like DC’s, check whether Stripe supports it yet.
File returns. Stripe calculates and records but doesn’t file on the basic plan. Stripe works with filing partners (Taxually, Marosa, HOST) who can do the filing for you. As you grow into many states, plan to use one of them.



=======
open questions: 

Stripe can’t do (you have to tell it):

Who owes the tax: U-DO or the store? If U-DO is a “marketplace facilitator” (the app that runs the sale and takes the payment), the law may say U-DO collects the tax, not the store. If you get this wrong, the customer gets taxed twice, or nobody pays it and the state comes after you. Stripe won’t decide this. It only does what you set up.
Where you’re registered. Stripe only charges tax in places you tell it you’re registered. If you’re not registered somewhere, it returns $0. You have to know where you should register.
What kind of item each thing is. You pick a “tax code” for each product (grocery food, prepared hot food, delivery fee, and so on). Stripe uses that code. If you pick the wrong code, you get the wrong tax, even with the right rate.
Filing. Stripe’s basic plan calculates and records. It doesn’t file or pay the tax for you.


the plan :

# Plan: tax only from Stripe Tax: review fixes, Step 5, app gate, pause switch

## Context
Steps 1–3 are built and uncommitted. Tax comes only from Stripe; there is no static rate anywhere.
Two review rounds found gaps. Jay's answers (2026-10-11):
- **Keep Stripe's answers on the order** (`tax_details`: copies of Stripe's IDs and amounts, nothing we make up).
- **Step 5 ships with 1–3**: record the tax with Stripe at capture, reverse it on refunds.

Rules: no rate, no typed tax amount, Stripe down → no order, mock = $0 stub,
**and now: no code rollback once a real order exists. The way to stop is "Pause checkout".**

## Checked in code (verify table)
| Item | Finding | Action |
|---|---|---|
| `Udo.Money.zero/0` | exists (`money.ex:35`) | none |
| `priced(` leftovers | none | none |
| `inserted_at` type | `timestamps()` = naive, so `from_naive!` is right | none |
| `~w(... united\ states)` | **bug**: splits into two words | plain list |
| `shown_fees_ok` | compares delivery + service fee only, never tax | the new tax gate below closes the gap |
| Client `tax_details` | `put_price` overwrites it; schema guards it after insert | explicit drop + test |
| Unknown JSON keys | Android `org.json` and iOS `JSONSerialization` / Codable ignore them | none |
| 409 `checkout_again` (POST /orders) | not retried (both retry only 5xx); both show `message` (`Checkout.kt:337-344`, `Checkout.swift:498`) | message says the hold was released |
| 422 `bad_address`/`no_address` (hold) | both show `message` and stop (`Checkout.kt:484`, `Checkout.swift:349`) | none |
| 426 `update_app` | already exists (`payment_errors.ex:64`); both apps show `message` | reused by the tax gate |
| `service_paused` | already exists; IC (`ServiceAreaService.swift:40`) and AC (`ServiceAreaException`) show the "We're paused" sheet | reused by Pause checkout |
| Sweeper capture of pending orders | `capture` returns `{:error, :tax_pending}` quietly, but re-reads them every 10 s | exclude them in the query |
| Nil `@taxes`/`@total` | only read via `money_or_status/2` | none |
| Legacy pickup at "picked" | orders don't store `delivery_mode` | admin tax-address form; count at deploy |
| `saved_address` default | same fallback `create_order` uses | read the address `put_location` resolved |
| Min version | checked by the apps **only at launch**; an open app can still order | the server-side tax gate covers it |
| Hold padding (reviewer 2, point 4) | hold = total × 1.15 (`Payments.hold_cents/1`); **every pick change** is refused if the basket could pass the hold (`picking.ex:953`), and "picked" too (`picking.ex:378`) | none: only Stripe's tax can push past the hold, so the "U-DO pays the gap" case is tax only |
| Quote → hold reuse (reviewer 2) | the 10-minute cache is **per server** (ETS). A quote on one server and the hold on another = two billed calls | reuse by calculation id (section 7) |
| Test-mode limit (reviewer 2) | `mix test` never calls Stripe (Mox + `fake_stripe_tax`) | none; only manual test-mode runs count toward the 1,000/day |

## 1. Old app builds: one total shown, another charged
**Where the apps get the tax before paying (answer):**
- **There is no app quote endpoint.** `Checkout.quote` is web only.
- Restaurant carts (kept on the phone): the phone works out **8%** (`IC/Birdy/Food/CartView.swift:264`,
  `AC/.../data/CartManager.kt:274`).
- Saved server carts: the cart API `tax` field (now `"0.00"` + `tax_pending`).
- After tapping Pay, the hold answer carries the server's `total`. Both apps then show it as the total
  (`Checkout.swift:366`, `Checkout.kt:483`) while the Stripe sheet opens. **But the Tax row still shows the
  phone's number**, and the total before the tap was the phone's. So my earlier claim (the customer sees
  Stripe's number before paying) is true only on the web.

**Fix:**
- **New endpoint** `POST /api/v1/payments/quote` (in `PaymentController`, no new file) → `Checkout.quote/3`.
  - Returns subtotal, fees, Stripe's tax, total, and `tax_cents`.
  - Same error codes as the hold (503 `tax_unavailable`, 422 `bad_address`/`no_address`).
- **Tax gate on the hold** (`Checkout.start/4`):
  - The client must send `shown_tax_cents`, the tax it displayed.
  - Missing → 426 `update_app`. Every old build is refused, even one that was already open.
  - Different from Stripe's → 409 `price_changed` with the new numbers, so the app re-quotes and shows them.
  - The web page sends the number it showed. A 10-minute-old cached quote can differ, so the web can
    get `price_changed` too. Then `CheckoutLive` re-quotes, shows the new tax and total with a short note
    ("Tax was updated. Please check the total."), and keeps the customer on the page. Pay is enabled again
    once the new quote is ready.
- **New IC and AC builds (customer)**: call `/payments/quote` on the checkout screen and show its Tax and
  Total. Remove the phone 8%. Show "Tax calculated at checkout" in the cart, and "Being finalized" for
  orders with `tax_pending`. Send `shown_tax_cents` on the hold. What the quote answer means:
  - **200**: show Stripe's tax and total; Pay enabled.
  - **404 (old server, before the flip)**: show "Tax calculated at checkout"; **Pay enabled**; the server
    prices it as today. Remove this branch in the next app release after the flip.
  - **Any error code** (503, 422, 429, `service_paused`): show the message; Pay disabled.
- **Limits on the quote endpoint** (a billed call open to any logged-in user):
  - Only calls that really reach Stripe count. A cached answer is free and isn't counted.
  - **Per user**: 20 Stripe calls an hour. Over it → 429 `too_many_tax_checks`, "Please wait a few
    minutes and try again." The same limit covers the web page and the hold.
  - **Overall cap, quotes only**: 800 Stripe calls an hour across all servers, for quotes (app, web page,
    admin "Check tax"). Over it → 503 `tax_unavailable` on quotes, plus one admin alert.
    **Holds, "picked", retries, recording and reversals are never blocked by this cap**, so quote spam
    can't stop a paying customer or a charge. Holds still count toward the per-user limit.
  - Counted in the database: one atomic `INSERT … ON CONFLICT DO UPDATE … RETURNING` on an hourly row
    in `metadata`. Same pattern as today's counter (`bump_tax_count`), so it works across servers.
    No new table. Rows are removed after a day.
  - Note: Stripe test mode allows only 1,000 calculations a day.
- **IP and AP (pros)**: grep checked. No tax math: the only "tax" is a "Tax Info" placeholder screen
  (`IP/Birdy/Account/Account.swift:120`, `AP/.../ui/account/Account.kt:223`), and every `0.08` is a color
  or opacity. No change needed. Admin "tax" pushes arrive there (type `tax_pending`).

## 2. No code rollback; "Pause checkout" instead
- **Switch**: `checkout_paused` in the existing site-variables row (`Udo.SiteVariables`, `metadata` table),
  with a toggle on /admin/site-variables. It holds no rate and no amount.
- **Read fresh** from the database by checkout (not the 1-minute cached copy), so every server stops at once.
- **When paused:**
  - `quote`, `start` and `place_order` return `:paused`. That's the existing `service_paused` code, so web
    and old apps show "We're paused… back soon". No hold, no order.
  - A `place_order` refused while paused **releases the card hold that already exists** (`refuse/3`,
    the same release as every other refusal).
  - "Picked" orders wait in "tax pending" (reason `paused`). No capture and no tax record until
    checkout is unpaused, then the sweeper resumes them.
- **Toggling it:**
  - **Admin only**: the page checks the admin role on mount, and the `handle_event` checks it again.
    It's logged with the admin id.
  - **Before it turns on**, a confirm step shows: "N picked orders will wait to be charged. The oldest
    card hold expires in X days."
- **While it's on:**
  - A red banner on /admin: "Checkout is paused since <time>".
  - An admin push when it starts, then every 12 hours, and a louder one once any held card has 2 days
    or less left, so it can't sit past the 7-day hold. Same atomic `metadata` incident pattern as
    "tax pending", so there's one push per step across servers.
- **Rule**: a code rollback (`gigalixir releases:rollback`) only before the first real order exists under
  the new code. After that: pause, fix forward, unpause.

## 3. Refund reversals (Stripe docs checked 2026-10-11, `docs.stripe.com/tax/payment-intent/custom`)
What the docs say:
- `flat_amount` is **negative** and is "the total amount to refund from the transaction, **including taxes**".
  It spreads over what is **left** on the transaction.
- "Fully reversing a transaction doesn't affect previous partial reversals." So `mode=full` after earlier
  partial reversals would reverse twice. **We never use `mode=full` after a partial.**
- "Reversing more than the amount of tax you collected returns an error." Up to **30 partial reversals**.
- `reference` must be unique across all transactions.

Rules:
- **Only once `transaction_id` exists**: a refund webhook before that sets `reversal_due: true` and leaves
  `todo = record`.
- **The handoff**: the record step saves `transaction_id` in the same row-locked write that sets
  `todo = reverse` if `reversal_due` is true (and clears `reversal_due`), otherwise clears `todo`.
  So an early refund is always reversed once the record is done.
- **Order of updates**: the webhook writes `todo`/`reversal_due` under the same row lock
  (`Picking.mutate`). Whichever comes second sees the other's change, so neither one can be lost.
- **Tip last**: the transaction never held the tip. A refund counts against items, fees and tax first,
  and against the tip only after those are fully refunded:
  `non_tip = captured − tip`;
  `taxable(this refund) = min(refunded_after, non_tip) − min(refunded_before, non_tip)`.
- **Tip-only refund**: a refund with metadata `udo_tip_only=true` reverses nothing. Stripe Dashboard
  refunds may not let us set this; I'll confirm in test mode. If they can't, a Dashboard refund always
  counts items first.
- **Cap**: each reversal is `min(taxable, transaction total − already reversed)`. Zero means no call.
- **Final refund after partials**: once the charge is fully refunded, reverse **all that's left**
  (`mode=partial`, `flat_amount = −remaining`). This also covers "uncovered" orders, where the customer
  paid less than the transaction.
- Reference and idempotency key: `<order number>-refund-<refund id>`. "Reference already used" counts as done.
- Saved per order: `reversed_cents` and the refund IDs done. All writes go through `Picking.mutate`
  (row lock).
- **Mock orders**: the `mock_order?` check is inside `record_tax` **and** inside `reverse_tax`.
- More than 30 reversals → stop, Logger.error and admin banner.

## 4. Admin "Tax address" form guardrails (`admin_orders_live.ex`, `picking.ex`)
- **Prefilled** with the order's delivery address, or with the store branch
  (`Orders.pickup_location/1`) when it's a pickup order.
- **Checked** before anything is sent: state must be a real US state or DC (fixed list); ZIP must be
  `12345` or `12345-6789`; street and city can't be blank.
- **"Check tax"**: one Stripe calculation. It shows the address Stripe used and the resulting tax and total.
  - It's billed, so it's limited to **3 checks per order per hour**. Then: "Wait a few minutes before
    checking again."
  - It also counts toward the overall hourly cap.
- **"Use this and charge"**: uses that same calculation if the basket hasn't changed (no second call),
  then captures.
- **Where it's recorded**:
  - The old and new address, admin id and time go only into the order's own audit list (a
    `final_adjustments` entry, type `tax_address`).
  - The Logger line gets only the order number and admin id, never an address.
- No tax amount field, ever.

## 5. Retries: error kinds, backoff, one server, recovery
- **Kinds, as their own `todo` values**:
  - `todo = final_tax`: retry kinds (`tax_unavailable`, `basket_changed`, `not_asked`, `paused`).
  - `todo = fix_address`: `no_address`, `bad_address`. The claim query only matches `final_tax`, so the
    sweeper never calls Stripe for these. Only the admin form moves them back to `final_tax`.
- **Backoff**: `tries`, `next_try_at`: 5 min, 15 min, 1 h, then daily. The first attempt has no
  `next_try_at`, so the query treats a missing one as "due now".
- **Claim**: one SQL merge, never read-modify-write:
  `UPDATE orders SET tax_details = tax_details || jsonb_build_object('next_try_at', $2::text, 'tries', coalesce((tax_details->>'tries')::int, 0) + 1) WHERE id = $1 AND tax_details->>'todo' = 'final_tax' AND coalesce((tax_details->>'next_try_at')::timestamptz, '-infinity') <= now() RETURNING id`.
  Only the server that wins calls Stripe. The same claim shape (its own `todo` value) is used for
  `record` and `reverse`.
- **Recovery**: when any retry succeeds, one SQL merge sets `next_try_at = now()` on every other
  `todo = final_tax` order, so they don't wait for the daily slot. `fix_address` orders are untouched.
- **No wasted calls**:
  - `complete/3` checks worker, status, open lines and "anything delivered" before asking Stripe.
  - `retry_tax/1` reads the order first; not pending → no call.
  - Admin retry skips the wait but still takes the claim.
- Alerts and banner name the reason ("Stripe isn't answering" / "N need a tax address" / "paused").

## 6. Sweeper scans and index
- One key, `tax_details.todo`, holds the next job: `final_tax` / `fix_address` → `record` → (none) →
  `reverse`. Only one job is open at a time.
- The record retries, refund reversals and final-tax retries run **only on the 5-minute tax tick**.
  50 orders per pass, only orders from the **last 100 days** (Stripe calculations expire at 90 days).
  Older ones are alerted, not called.
- **Index**, as a second repo migration so dev and test match prod:
  `priv/repo/migrations/20261018120100_add_orders_tax_todo_index.exs` with `@disable_ddl_transaction true`
  and `@disable_migration_lock true`:
  `create index(:orders, ["(tax_details->>'todo')"], name: :orders_tax_todo_idx, where: "tax_details->>'todo' IS NOT NULL", concurrently: true)`.
- `tax_pending?/1`, `tax_pending_query/0`, the banner and the order JSON read
  `todo in ('final_tax', 'fix_address')`.

## 7. Hold expiry for every waiting order + the day-5 rule (Jay chose this, 2026-10-11)
Background: there's no hold without Stripe's checkout tax (already built). The waiting happens at
"picked", when the server asks Stripe for the tax on the final basket and gets no answer.
- **Alerts for every waiting order**, whatever the reason (`final_tax`, `fix_address`, `paused`):
  - The incident pushes already include "oldest hold: X days left" (`check_tax_incident/1`).
  - Added: a louder push once any waiting order's hold has **2 days or less** left.
  - The banner shows days left per order.
- **Day 5** (5 days after the hold, on the tax tick), if there's still no final Stripe answer:
  - **Charge**: the picked basket + fees + tip + **the tax Stripe gave at checkout** (`tax_details.tax_cents`,
    the number the customer saw), capped at the hold.
  - **Record**: the **checkout calculation** with Stripe (it's valid for 90 days), so the tax charged
    and the tax recorded are the same number.
  - **Mark**: `tax_details.charged_with = "checkout_tax"`, an audit entry, and a list on /admin
    ("charged with checkout tax: review"). When the basket changed a lot, the admin can adjust it in the
    Stripe Dashboard.
  - **Pause** doesn't stop the day-5 charge. Free groceries are worse than a checkout-tax charge.
  - **Second switch: "Also stop day-5 charges"**, off by default, next to Pause on /admin/site-variables.
    It's for when the bug is in the charging code itself. Admin only, checked in the handler too, and logged.
    While it's on, the banner says "Day-5 charges stopped". The ≤2-days push still fires.
  - **Who reviews**: the list on /admin shows each order with "Mark reviewed" (admin id + time saved in
    the order's audit list). Until every entry is marked, the /admin banner shows the count and admins get
    one push a day. The owner of this list is named in the rollout checklist (Jay to pick).
- **Orders from before the flip** have no checkout Stripe tax (their checkout tax was 8%). They get **no
  day-5 charge**: the loud alert and the admin tax-address path only. Using their 8% would break the rule.
- Tests: day 4 → nothing; day 5 → charged with checkout tax, checkout calc recorded, marked; capped at
  the hold; pre-flip order on day 5 → alert only; ≤2 days push once; Pause on → day-5 still charges;
  "stop day-5 charges" on → no charge, alert still sent; "Mark reviewed" by a non-admin → refused.
- **Scheduled orders (reviewer question)**: checked, there's no scheduling. The server has no
  scheduled-delivery field, and the apps only show an ETA text ("20-35 min", `GStore.swift:384`). Holds
  are placed at checkout for orders picked the same day. If scheduling is ever added, the hold must be
  placed close to picking time instead (its own ticket then).

## 8. Orders placed before the flip (rule written down)
- **The rule (Jay, earlier round)**: at "picked" they get a **fresh Stripe calculation** at their delivery
  address. They are **not** charged the old 8% way. The reviewer suggested 8%; that breaks the
  no-static-rate rule, so it's refused.
- **What the customer sees**: they saw 8% at checkout. The picked total is always final anyway (weights,
  swaps), and the order page shows the final tax.
- **If Stripe's tax pushes it over the hold**: capture the hold, and the gap is saved as `uncovered_cents`
  (U-DO's cost). Same as for new orders.
- **Recorded with Stripe**: yes (the fresh calculation is a real one); `source = "legacy"`.
- **No usable address**: `fix_address` → admin form. No day-5 charge (section 7).
- Tests (already in `payments_tax_checkout_test.exs`, "legacy" describe): fresh calculation, no 8%,
  over-hold capture; plus the new: legacy order recorded with Stripe; legacy + no ZIP → `fix_address`.

## 9. Reuse the quote's calculation at the hold
- The quote answer includes `tax_calc` (the calculation id). New apps and the web send it back with the hold.
- The hold reads that calculation from Stripe (`GET /v1/tax/calculations/{id}` and its line items) and
  reuses it only if its line amounts, shipping and address match what the hold would send and it hasn't
  expired. Otherwise it makes a new calculation and the gate decides (`price_changed` or ok).
- **To confirm in the pricing docs before building**: that reading a calculation isn't billed like
  creating one. If it is billed, the hold keeps today's cache-only reuse.

## Step 5: record at capture
- **Adapter** (`stripe.ex`, `adapter.ex`, `log_adapter.ex`):
  - `record_tax` → `POST /v1/tax/transactions/create_from_calculation`
  - `reverse_tax` → `POST /v1/tax/transactions/create_reversal` (`mode=partial`, `flat_amount`)
  - `list_refunds` → `GET /v1/refunds?payment_intent=` (all pages)
- **After a successful capture** (and the "already succeeded" path):
  - Set `todo = record`, then record. Reference = order number, key `taxtx:<order id>`.
  - Saves `transaction_id` and clears `todo`.
  - The full calculation is recorded even when the tax went over the hold (U-DO pays that gap).
- **Failure**: retried on the tax tick with the same key.
  - Past `expires_at`: Logger.error + banner "tax not recorded", for a manual fix in the Stripe Dashboard.
  - While paused: waits.
- **Webhook** `charge.refunded`: keeps today's status update. If `transaction_id` exists, it sets
  `todo = reverse`; otherwise `reversal_due: true` (the record step hands off, see section 3).

## Small fixes (agreed)
- `~w` country list.
- Drop client `tax_details`.
- Line-tax guard: if the line taxes don't add up to Stripe's total, use the overall rate and log it.
  Fix the fixture: 25 + 9 + 30 = 64.
- Sweeper capture query skips pending orders.
- Ignore `{:exit, {:shutdown, :cancel}}` from an old quote.
- Delete the dead `@tax_rate` comment.

## Tests (added to the earlier list)
- **Quote and tax gate:**
  - quote endpoint (ok, 503, 422)
  - hold without `shown_tax_cents` → 426
  - hold with a different shown tax → 409 `price_changed`
  - web: `price_changed` → re-quote, stays on the page, new total shown
  - per-user limit → 429; a cached answer doesn't count; overall cap → 503 + one alert
  - **quote cap used up → a hold (and a "picked" charge) still goes through**
- **Pause:**
  - quote/hold/order → `service_paused`, no PaymentIntent
  - `place_order` while paused → the existing hold is released
  - "picked" while paused → pending, no capture, resumes after unpause
  - toggle by a non-admin (handler check) → refused
  - confirm text shows the count and days left; banner; re-push at 12 h and at ≤2 days left, one per step
- **Record → reverse handoff:**
  - refund before the record → after the record, `todo = reverse` and it's reversed
  - refund after the record → reversed directly
- **Reversals:**
  - webhook before the record → queued, then reversed
  - partial, then the final refund → partial for the remainder (never `full`)
  - cap at the remainder
  - tip-only refund → nothing reversed
  - refund that reaches the tip → only the non-tip part reversed
  - uncovered order fully refunded → all reversed
  - mock order → no call for record or reverse
  - repeated webhook → one reversal
- **Admin tax address:**
  - prefill (delivery and pickup)
  - bad state/ZIP refused
  - "Check tax" then "Use this" → one Stripe call
  - 4th "Check tax" in an hour → refused, no call
  - audit entry has the old and new address; the Logger line has none
- **Retries:**
  - `fix_address` orders → never claimed, no call
  - first attempt (no `next_try_at`) → claimed
  - claim by two sweeps at once → one call
  - success resets the other orders' `next_try_at`
  - claim merge keeps a field another writer set
  - scans skip orders older than 100 days

## Cost (stripe.com/tax/pricing, checked 2026-10-11, Tax Basic)
- 50¢ per **recorded transaction** in a registered state.
- Each recorded transaction includes 10 calculations; extra calculations are 5¢ each.
- So quotes that never become orders use up that allowance and then cost 5¢ each. That's why the per-user
  limit and the quote cap exist.
- Filing isn't included.

## Rollout (in order)
1. **Go-live blocker: the accountant's answer on what we tax** (items, or only our own fees), and whether
   U-DO is a **marketplace facilitator** in each state (then U-DO collects the tax, not the store).
   Taxing items the store already taxed is double tax.
   - `Payments.tax_lines/3` is one function. It's built now as a draft and finalized to the answer before
     go-live; nothing else changes with it.
   - Also: tax codes.
2. **Stripe Dashboard, test mode, then the same in live mode**:
   - Tax on, head office, Exclusive, registrations
   - default product and shipping codes
   - **set `TAX_CODE_GROCERY`**
3. **Live webhook endpoint**: subscribed to `charge.refunded` (plus the events it has today). Check in
   Dashboard → Developers → Webhooks for live mode.
4. **New IC and AC builds** (quote endpoint, no phone 8%, `shown_tax_cents`) released in the stores.
   - Until the server flip, they get 404 from the quote endpoint: they show "Tax calculated at checkout",
     **Pay stays enabled**, and the old server prices the order as today.
   - Meanwhile all the server work is tested in Stripe **test mode**.
5. **Pick the flip date (your call)**:
   - At the flip, the tax gate refuses every build without `shown_tax_cents` (426 "Please update").
     Users who haven't updated can't order until they do.
   - Watch the "Versions in use" table on /admin (App updates) and flip once most IC and AC launches are
     on the new builds. The app store releases are the critical path.
6. **Raise the min version** for IC and AC on /admin right at the flip, not earlier. The min version
   blocks at app launch, so raising it before the flip would lock users out of an app that still works.
7. **Server flip** (only after steps 1–6):
   - Check the admins have the Pros app logged in.
   - Flip at a quiet time, when few orders are open.
   - Count open orders:
     `SELECT count(*) FROM orders WHERE status NOT IN ('picked','in_transit','completed','cancelled');`
   - **Open orders with no usable tax address** (no 5-digit ZIP). They have no day-5 safety net, so fix
     them by hand before flipping:
     `SELECT order_number FROM orders WHERE status NOT IN ('picked','in_transit','completed','cancelled') AND NOT (coalesce(delivery_address->>'street', '') ~ '\m\d{5}(-\d{4})?\M');`
     (Saved addresses are one text line in `delivery_address.street`; I'll confirm the key on the real
     rows before the flip.)
   - Name the owner of the "charged with checkout tax" review list.
   - SQL on prod, then deploy. One person runs it from this checklist, one statement at a time.
     Each is safe to run twice (`IF NOT EXISTS` / `ON CONFLICT`).
     (The reviewer asked for a dry run on a copy of the database. Our rule is no database copies, so
     this checklist replaces it.)
   ```sql
   -- 1
   ALTER TABLE orders ADD COLUMN IF NOT EXISTS tax_details jsonb;
   -- 2 (on its own, not inside a transaction)
   CREATE INDEX CONCURRENTLY IF NOT EXISTS orders_tax_todo_idx ON orders ((tax_details->>'todo')) WHERE tax_details->>'todo' IS NOT NULL;
   -- 3
   INSERT INTO schema_migrations (version, inserted_at) VALUES (20261018120000, now()), (20261018120100, now()) ON CONFLICT DO NOTHING;
   -- 4: check (expect: tax_details | jsonb, and the index valid = true)
   SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'orders' AND column_name = 'tax_details';
   SELECT indisvalid FROM pg_index WHERE indexrelid = 'orders_tax_todo_idx'::regclass;
   ```
   If step 4 shows the index as not valid (a concurrent build can fail), drop it and run step 2 again.
8. **One small real order**:
   - the hold metadata has `tax_calc`
   - after "picked", Dashboard → Tax → Transactions shows it (reference = order number)
   - refund $1 → a partial reversal appears
9. **If broken**: before step 8's order exists, code rollback is allowed. After it: **Pause checkout**,
   fix forward, unpause.
10. **Next app release after the flip**: remove the 404 "old server" branch from IC and AC.

## Verification
- `mix test` where the test database exists (only the 5 known failures); send the output.
  DB-free tests via `MIX_ENV=test mix run --no-start`.
- Test mode:
  - Stripe blocked → pending, one push, retries at 5/15/60 min, all resume when one succeeds.
  - ZIP-less address → "needs a tax address", fixed in admin → charged.
  - Pause → web and both apps show "We're paused", no PaymentIntent.
  - Old app build → 426 "Please update".

## Scope / not mine
- Its own commit, not this one: ContactLive + its test, `testPages/`, `features.md`, `app.css` comment,
  `CLAUDE.md`. The contact test needs Jay's `full_bleed` layout change.
- /admin/pricing "Try it" with an address box: later (Step 8).
- **Admin refund page (new ticket)**: today refunds are only made in the Stripe Dashboard (the /admin
  "Refunds" card is a placeholder). If a test-mode check shows Dashboard refunds can't carry
  `udo_tip_only`, tip-only refunds wait for this page. Until then a Dashboard refund always counts items first.
