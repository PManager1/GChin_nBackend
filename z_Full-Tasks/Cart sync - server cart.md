# Cart sync: the server cart as the single source of truth

Status: proposal for review. This is a separate ticket from "Order again", and it decides how step 4 (the mobile order-history screens) gets built.

## Where things stand

| | Where the cart lives | Survives a relaunch | Visible on other devices |
|---|---|---|---|
| Web | Postgres: `carts` and `cart_items`, one cart per user per store | Yes | Yes (web only) |
| IC | In memory (`CartManager.shared`), one store at a time | No | No |
| AC | In memory (`object CartManager`), one store at a time | No | No |

So a customer who fills a cart on the web can't see it on their phone, and the reverse. A phone cart is also lost when the app is killed.

The server already has a cart API, `/api/v1/carts/...`, but nothing calls it, and it can't work as written:
- Every action reads `conn.assigns.current_user_id`, but the auth plug sets `:current_user`. Every call fails.
- It returns Ecto structs directly, and those have no JSON encoder.
- `quantity` arrives as a string, so `"0"` never deletes a line.
- `cart_json.ex` is a copy of the address view.

## Proposal

The server cart becomes the only cart. The web already uses it. IC and AC keep a copy in memory only to draw the screen, and replace that copy with whatever the server sends back.

### Server changes
1. **Fix the cart API:** use `current_user`, add a real `CartJSON`, cast `quantity` to an integer, and return 404 for another user's cart.
2. **Add endpoints:**
   - `DELETE /carts/:brand_id` (clear).
   - `PUT /carts/:brand_id` (replace all lines in one call).
   - `POST /carts/:brand_id/reorder` (`{order_id, mode: check|replace|merge}`). This wraps `Reorder.into_cart/3`, and its 409 `cart_not_empty` is the same as the web's.
3. **Add `options` and `note` to `cart_items`.** Restaurant lines need both, and they must be part of the line key so that "Burger, no onions" and "Burger" stay separate lines.
4. **Every write returns the whole cart,** with server-calculated totals, so the apps never compute money themselves.

### How the apps load and refresh the cart
- **When to fetch:** `GET /carts/active` on launch and when the app comes back to the foreground. `GET /carts/:brand_id` when a store opens.
- **Edits:** the app updates the screen right away, sends the change, then replaces its copy with the server's response. If the call fails, it shows the server's cart again with a short message.
- **Live updates:** the server already broadcasts `cart:<user_id>` on every change. Relay that through the existing user socket, so a phone updates when the web cart changes. Until that's in place, refreshing on foreground is enough.
- **Offline:** no offline cart. Adding while offline shows "You're offline". Checkout already needs the network.
- **Migration:** on the first launch of the new build, if the in-memory cart has items, push them with `PUT /carts/:brand_id` once. In practice that cart is almost always empty after an update, because a relaunch clears it.

### What changes in the "Order again" logic
- **Checkout clear:** the apps send `cartId` and `cart_item_ids` with the order, so the server removes the ordered lines in the same transaction, exactly as it does for the web today. Each app then refreshes instead of clearing locally.
- **Reorder:** the apps call `POST /carts/:brand_id/reorder` instead of `POST /orders/:id/reorder` followed by filling a local cart. The "Replace or add?" prompt is driven by the server's 409, the same as on the web. `POST /orders/:id/reorder` can stay for older builds.
- **Local code that goes away:** `CartManager.clear()` after an order and the planned `loadFromReorder` become a call to refresh from the server.
- **One store at a time:** the apps would need to handle several store carts, as the web does, or show only the most recent one.

## Cost
- Server: about 2–3 days, mostly the API rewrite, the options/note columns and tests.
- Each app: about 3–4 days. `CartManager` becomes a thin client, and every screen that edits the cart needs updating (store, aisle, cart, checkout).

## Recommendation for step 4

**Build step 4 against the local carts now, and do cart sync next as its own ticket.**

- **Most of step 4 doesn't touch the cart.** The history and detail screens read `GET /orders`, which works today and is paginated. Only the "Order again" button touches the cart, and that's a single function per app (`loadFromReorder`) plus the replace-or-add prompt.
- **Little is thrown away.** When cart sync lands, that one function becomes "call the reorder endpoint, then refresh", and the prompt switches to reading the server's 409. Everything else in step 4 stays.
- **Waiting is expensive.** It would hold the order-history screens, which customers need regardless, behind a 1–2 week rewrite of how both apps handle carts.

If you'd rather have only one set of mobile cart code, the alternative is to do cart sync first and then build step 4 straight against the server cart. That ships everything about 2 weeks later and avoids writing `loadFromReorder` twice.

**Decision needed:** build step 4 against local carts now, or do cart sync first.
