# ==================
# ==================
# ==================
# ==================


# ======== on_mount vs PubSub ==========


You hit the nail on the head—on_mount only sets initial state when a LiveView first loads, but Phoenix.PubSub is the exact Elixir superpower you are looking for to handle instant, real-time state sync across tabs and pages.

on_mount and PubSub are actually complementary tools that solve two distinct problems.

on_mount vs PubSub

on_mount (Initial State on Navigation): Reads data from the database or session when a page mounts. It ensures @current_address exists the moment a user lands on /gstore/1 or /checkout. However, if the address changes in Tab A, Tab B will not know about it via on_mount alone until Tab B is refreshed or navigated.

PubSub (Instant Real-Time Sync): Pushes updates instantly across Elixir processes. If a user updates their address in a modal, PubSub broadcasts that new address to every open tab, component, and LiveView listening on that user's channel without requiring a page reload.


# ==================

Capturing the patterns you landed on today: "phone is always normalized via format_phone/1, called once, at the boundary" / "shared-PK tables use define_field: false" / "



# ==================


@impl true
  def update(assigns, socket) do
    {:ok,
      socket
      |> assign(assigns)
      |> assign_new(:saved_addresses, fn -> [] end)
    # ... keep your other assign_new lines here ...
    }
  end

  Here is a step-by-step breakdown of what that code snippet does in a Phoenix LiveView component:

    @impl true: This is an Elixir compiler attribute indicating that the function below implements a behavior callback—in this case, the update/2 callback required by Phoenix.LiveComponent.

def update(assigns, socket): This is the mandatory callback function invoked whenever the parent view sends new data (assigns) down to this LiveComponent before it renders.

{:ok, socket ...}: LiveComponent callbacks must return an tuple containing {:ok, updated_socket} so the component knows it successfully processed the new assigns and is ready to render.

socket |> assign(assigns): This takes the incoming socket, pipes it through the assign/2 function, and merges all the fresh attributes passed down from the parent view into the component's internal socket state.

|> assign_new(:saved_addresses, fn -> [] end): This acts as a safe fallback. It checks if :saved_addresses already exists in the socket assigns; if it does not, it executes the anonymous function (fn -> [] end) to assign it an empty list by default. This prevents crashes (like the KeyError you just ran into) if a parent view forgets to pass that specific assign.

# ==================

so what this code chagned that previous code wasn't donig ?: 
saved_addresses={assigns[:saved_addresses] || []}


assigns[:saved_addresses] || [] uses safe map lookup:

assigns[:saved_addresses] checks for the key gracefully. If it doesn't exist, it returns nil instead of crashing.

|| [] acts as a fallback. If the result is nil, it defaults to an empty list so the code keeps running without error.

# ==================

Adding alias Udo.Accounts.UserToken tells the Elixir compiler:

"Whenever I type UserToken in this file, automatically know I mean Udo.Accounts.UserToken."

# ==================
Plug : 

A plug acts as an HTTP middleware gatekeeper for your application

Why use a plug?
Reusability and DRY Code: If you build 30 different mobile API endpoints (favorites, cart, orders, profile updates), every single one of them needs to know who is making the request. The plug handles that check automatically.

Security by Default: It acts as a bouncer. If a request doesn't have a valid, unexpired token, the plug stops it right there and returns a 401 Unauthorized response before your controller code ever runs.

# ==================
# ==================
# ==================
# ==================
# ==================
# ==================
# ==================
