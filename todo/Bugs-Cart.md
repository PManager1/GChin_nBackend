

Two very different files here — cart_url.ex is fine as-is with one latent bug worth fixing; cart_actions.ex has a real, load-bearing bug in it and also reintroduces the exact duplication problem you're trying to eliminate, just moved to a new location.

cart_url.ex — keep as its own file, it's a legitimate distinct concern

URL encode/decode for deep-linking has nothing to do with cart mutation or persistence — it's serialization logic, correctly isolated. One real bug: in build_cart_query, you pass item.replacements || [] (a list) into URI.encode_query/1. URI.encode_query expects a flat map/keyword list of scalar-convertible values — passing a list as a value will either raise or silently produce garbage (URI.encode_query calls to_string on values, and a list doesn't have a friendly String.Chars implementation unless it's a charlist). If replacements is ever non-empty, this will blow up at encode time. Test it with a non-empty replacements list before this ships, and if it breaks, encode that field separately (e.g. Jason.encode!(item.replacements) |> Base.url_encode64()) rather than relying on URI.encode_query to handle nested structures it wasn't built for.

cart_actions.ex — this has a real bug, not just a style issue

The catch-all clause is the problem:

elixir
def handle_event(event, params, socket) do
  if function_exported?(__MODULE__, :handle_cart_event, 3) do
    ...

use UdoWeb.CartActions is a compile-time macro expansion — it injects this quoted code inline, at the point in the file where use appears. Elixir compiles multiple clauses of the same function in file order. Since use UdoWeb.CartActions almost certainly sits near the top of each LiveView (before that LiveView's own handle_event definitions), the catch-all handle_event(event, params, socket) clause gets compiled before any of the LiveView's own specific clauses ("toggle_cart", "add_to_cart", etc. in GStoreLive/HomeLive). Elixir pattern-matches top to bottom — a bare 3-arity variable pattern matches everything, so this catch-all will intercept every event first, and the LiveView's own subsequently-defined handle_event clauses become unreachable dead code, silently. You'd only discover this at runtime when toggle_cart or add_to_cart stop firing — the compiler won't warn you cleanly about this because of the function_exported?/apply indirection masking it. This is exactly the kind of subtle, hard-to-trace bug that macro-based clause injection tends to produce, and it's a big part of why the Phoenix community leans away from this pattern.

Beyond the bug, this file also puts business logic back in the web layer — which is the same problem you already fixed once, just relocated. persist_cart (fire-and-forget Task.start) and compute_summary are reimplemented here, duplicating what should live in Udo.Cart as remove_item_with_summary/increment_item_with_summary/decrement_item_with_summary. You now have two independent places computing "what's the cart summary after a mutation" — this file, and the context functions from two turns ago. That's the identical class of drift risk (badge vs. drawer disagreeing) that caused this entire thread, just between two Elixir modules now instead of two LiveView assigns.

The actual fix: skip the macro, use the LiveComponent we already agreed on. A LiveComponent solves both problems at once, more idiomatically:

It has its own isolated handle_event/3 — no clause-ordering collision with the parent LiveView is possible, because component events and parent events are dispatched through completely separate mechanisms (phx-target={@myself} vs. plain phx-click). The bug above cannot occur.
It calls straight into Udo.Cart.remove_item_with_summary/3 etc. — no reimplementation of persist/summary logic, no duplication, single source of truth.
elixir
defmodule UdoWeb.CartDrawerComponent do
  use UdoWeb.LiveComponent

  def handle_event("remove_item", %{"product_id" => id}, socket) do
    {cart, summary} = Udo.Cart.remove_item_with_summary(socket.assigns.cart, id, socket.assigns.current_user)
    send(self(), {:cart_updated, cart, summary})  # parent LiveView updates its own assigns
    {:noreply, assign(socket, cart: cart)}
  end
  # increment_item / decrement_item follow the same shape
end

Each LiveView mounts <.live_component module={UdoWeb.CartDrawerComponent} id="cart-drawer" cart={@cart} current_user={@current_user} /> and has one handle_info({:cart_updated, cart, summary}, socket) to sync its own active_cart_summary for the badge. That's the whole integration surface per LiveView — no macro, no use, no clause-ordering risk, and zero duplicated persistence/summary logic.

So: delete cart_actions.ex once the component exists (its entire job — shared cart event handling — is what the component does, correctly), keep cart_url.ex after fixing the replacements encoding, and route everything through Udo.Cart's _with_summary functions as the single source of truth for both persistence and summary computation.