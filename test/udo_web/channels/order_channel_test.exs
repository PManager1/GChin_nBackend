defmodule UdoWeb.OrderChannelTest do
  use UdoWeb.ChannelCase

  import Udo.ChatFixtures, only: [user!: 0, user!: 2]
  import Udo.PickingFixtures

  alias Udo.Picking
  alias UdoWeb.UserSocket

  defp socket_for(user) do
    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, socket} = connect(UserSocket, %{}, connect_info: %{x_headers: [{"x-auth-token", token}]})
    socket
  end

  defp pick(order, worker, name, status) do
    item = line(order, name)
    Picking.update_item(order.id, worker, item["line_id"], %{"status" => status, "base_version" => item["version"]})
  end

  setup do
    customer = user!("Priya", "Customer")
    worker = provider!("Maria")
    order = order!(customer)
    {:ok, customer: customer, worker: worker, order: order}
  end

  test "the customer sees each pick live, with the shopper's first name and no last name", ctx do
    %{customer: customer, worker: worker, order: order} = ctx

    {:ok, reply, _socket} = subscribe_and_join(socket_for(customer), "order:#{order.id}", %{})
    assert reply.shopper_state == "none"
    assert reply.rev == 0

    {:ok, order} = Picking.claim(order.id, worker)
    assert_push "order_updated", %{shopper_state: "assigned", shopper: %{first_name: "Maria", initial: "M"}}

    {:ok, _} = pick(order, worker, "Milk", "found")
    assert_push "order_updated", %{rev: rev, items: items}
    assert rev == order.rev + 1
    assert Enum.find(items, &(&1["name"] == "Milk"))["pick_status"] == "found"
    # Customers don't get store details.
    refute Map.has_key?(hd(items), "aisle")

    # Exactly one frame per change.
    refute_push "order_updated", _
  end

  test "the shopper gets the worker view, and is cut off after giving the order back", ctx do
    %{worker: worker, order: order} = ctx
    {:ok, _} = Picking.claim(order.id, worker)

    {:ok, reply, socket} = subscribe_and_join(socket_for(worker), "order:#{order.id}", %{})
    assert Map.has_key?(reply, :customer)
    ref = push(socket, "ping", %{})
    assert_reply ref, :ok

    {:ok, _} = Picking.unclaim(order.id, worker)
    assert_push "access_ended", %{reason: "released"}
  end

  test "a previewing provider never gets customer details and is cut off when someone claims", ctx do
    %{worker: worker, order: order} = ctx

    {:ok, reply, _socket} = subscribe_and_join(socket_for(provider!("Other")), "order:#{order.id}", %{})
    refute Map.has_key?(reply, :customer)
    refute Map.has_key?(reply, :delivery_address)

    {:ok, _} = Picking.claim(order.id, worker)
    assert_push "access_ended", %{reason: "claimed"}
    refute_push "order_updated", _
  end

  test "strangers can't join", %{order: order} do
    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "order:#{order.id}", %{})

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket_for(user!()), "order:not-a-uuid", %{})
  end

  describe "live location" do
    alias Udo.{Repo, Tracking}
    alias Udo.Orders.Order
    alias Udo.Tracking.Geolog

    @fix %{"lat" => 38.9, "lng" => -77.03, "accuracy" => 8, "heading" => 90, "speed" => 5}

    defp out_for_delivery!(order, worker, status \\ "picked") do
      order |> Order.pick_changeset(%{status: status, shopper_id: worker.id}) |> Repo.update!()
    end

    defp join!(user, order) do
      {:ok, _reply, socket} = subscribe_and_join(socket_for(user), "order:#{order.id}", %{})
      socket
    end

    # The customer's channel runs in its own process, so push to it from the
    # worker's socket and watch the customer's frames on the test process.
    defp customer_joined(customer, order) do
      {:ok, _reply, _socket} = subscribe_and_join(socket_for(customer), "order:#{order.id}", %{})
    end

    test "the shopper's location reaches the customer, about once per 2s", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker)
      worker_socket = join!(worker, order)
      customer_joined(customer, order)

      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok
      assert_push "worker_location", %{lat: 38.9, lng: -77.03, heading: 90.0, speed: 5.0, at: %DateTime{}}

      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok, %{dropped: "throttle"}
      refute_push "worker_location", _
    end

    test "saves the first point, then waits 20s before the next (last_logged_at is kept)", ctx do
      %{worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker)
      worker_socket = join!(worker, order)

      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok
      assert Repo.aggregate(Geolog, :count) == 1

      Process.sleep(Tracking.min_live_interval_ms() + 100)
      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok
      assert Repo.aggregate(Geolog, :count) == 1
    end

    test "nothing is shared while the shopper is still picking", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker, "picking")
      worker_socket = join!(worker, order)
      customer_joined(customer, order)

      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok, %{tracking: false}
      refute_push "worker_location", _
      assert Repo.aggregate(Geolog, :count) == 0
    end

    test "bad fixes are dropped with a reason", ctx do
      %{worker: worker, order: order} = ctx
      worker_socket = join!(worker, out_for_delivery!(order, worker))

      ref = push(worker_socket, "location", %{"lat" => 0, "lng" => 0, "accuracy" => 5})
      assert_reply ref, :ok, %{dropped: "invalid"}
      ref = push(worker_socket, "location", Map.put(@fix, "accuracy", 80))
      assert_reply ref, :ok, %{dropped: "accuracy"}
    end

    test "only the order's shopper may send locations", ctx do
      %{customer: customer, order: order, worker: worker} = ctx
      order = out_for_delivery!(order, worker)

      ref = push(join!(customer, order), "location", @fix)
      assert_reply ref, :error, %{reason: "forbidden"}

      # Another provider can't even join an order someone holds.
      assert {:error, %{reason: "unauthorized"}} =
               subscribe_and_join(socket_for(provider!("Other")), "order:#{order.id}", %{})
    end

    test "delivery ends tracking for the customer even with no shopper connected", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker, "in_transit")
      customer_joined(customer, order)

      {:ok, _} = Picking.deliver(order.id, worker)
      assert_push "tracking_ended", %{reason: "completed"}
    end

    test "after delivery the shopper's channel stops broadcasting", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker)
      worker_socket = join!(worker, order)
      customer_joined(customer, order)

      {:ok, _} = Picking.deliver(order.id, worker)
      assert_push "tracking_ended", %{reason: "completed"}

      ref = push(worker_socket, "location", @fix)
      assert_reply ref, :ok, %{tracking: false}
      refute_push "worker_location", _
    end

    test "on join the customer gets the current shopper's last point, never an earlier shopper's", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      order = out_for_delivery!(order, worker)
      {:ok, point} = Tracking.validate_point(@fix)
      {:logged, _} = Tracking.maybe_log(order.id, worker.id, point, nil)

      customer_joined(customer, order)
      assert_push "worker_location", %{lat: 38.9, heading: 90.0}

      # Reassigned to someone else: the old shopper's point isn't shown.
      order |> Order.pick_changeset(%{shopper_id: provider!("Next").id}) |> Repo.update!()
      customer_joined(customer, order)
      refute_push "worker_location", _
    end
  end

  describe "offers:lobby" do
    test "only providers can join; they get the offers still open", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      assert {:error, %{reason: "unauthorized"}} = subscribe_and_join(socket_for(customer), "offers:lobby", %{})

      # Not offered yet (placed before offers existed): not listed.
      assert {:ok, %{offers: []}, _socket} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})

      :ok = Udo.Orders.send_offer(order, push: false)
      assert {:ok, %{offers: [%{offer_id: id}]}, _socket} = subscribe_and_join(socket_for(provider!("Ana")), "offers:lobby", %{})
      assert id == order.id
    end

    test "a worker who needs a selfie can't join, unless busy with an order (then no offers)", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      admin = admin!()
      :ok = Udo.Orders.Selfie.request(worker.id, admin.id)
      assert {:error, %{reason: "selfie_required"}} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})

      {:ok, _} = Picking.claim(order.id, worker)
      :ok = Udo.Orders.send_offer(order!(customer), push: false)
      assert {:ok, %{offers: []}, _socket} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})
    end

    test "every-time mode never stops a reconnect (already online)", %{worker: worker} do
      :ok = Udo.Orders.Selfie.put_mode("every_time", worker.id)
      :ok = Udo.Orders.set_online(worker.id, true)
      assert {:ok, _reply, _socket} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})
    end

    test "an admin's request reaches the worker's lobby: told, then no more offers", ctx do
      %{customer: customer} = ctx
      ana = provider!("Ana")
      {:ok, _reply, socket} = subscribe_and_join(socket_for(ana), "offers:lobby", %{})
      Process.unlink(socket.channel_pid)
      ref = Process.monitor(socket.channel_pid)

      :ok = Udo.Orders.Selfie.request(ana.id, admin!().id)
      assert_push "selfie_required", %{reason: "requested"}
      assert_receive {:DOWN, ^ref, _, _, _}

      :ok = Udo.Orders.send_offer(order!(customer), push: false)
      refute_push "offer", _
    end

    test "a new offer pops up live; a claim closes it everywhere", ctx do
      %{worker: worker, order: order} = ctx
      {:ok, _reply, _socket} = subscribe_and_join(socket_for(provider!("Ana")), "offers:lobby", %{})
      id = order.id

      :ok = Udo.Orders.send_offer(order, push: false)
      assert_push "offer", %{offer_id: ^id, type: "grocery", details: %{item_count: 3}}

      {:ok, _} = Picking.claim(order.id, worker)
      assert_push "offer_taken", %{offer_id: ^id, reason: "claimed"}
    end

    test "an offer the worker declined (✕) isn't in their join reply or sent live", ctx do
      %{customer: customer} = ctx
      ana = provider!("Ana")
      declined = order!(customer)
      :ok = Udo.Orders.send_offer(declined, push: false)
      :ok = Udo.Orders.decline_offer(declined.id, ana)

      assert {:ok, %{offers: []}, _socket} = subscribe_and_join(socket_for(ana), "offers:lobby", %{})

      :ok = Udo.Orders.send_offer(declined, push: false)
      refute_push "offer", _

      fresh = order!(customer)
      fresh_id = fresh.id
      :ok = Udo.Orders.send_offer(fresh, push: false)
      assert_push "offer", %{offer_id: ^fresh_id}
    end

    test "a worker busy with an order gets no offers, in the join reply or live", ctx do
      %{customer: customer, worker: worker, order: order} = ctx
      {:ok, _} = Picking.claim(order.id, worker)
      open = order!(customer)
      :ok = Udo.Orders.send_offer(open, push: false)

      assert {:ok, %{offers: []}, _socket} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})

      :ok = Udo.Orders.send_offer(order!(customer), push: false)
      refute_push "offer", _
    end
  end

  describe "mock offers (FIX: temporary, testers only)" do
    setup do
      Udo.ZoneFixtures.stub_google()
      mock_store!("grocery")
      {:ok, tester: tester!()}
    end

    test "a regular worker never sees a mock offer, live or in the join reply", %{worker: worker, tester: tester} do
      {:ok, mock} = Udo.Orders.create_mock_order(tester, "grocery")
      assert {:ok, %{offers: offers}, _socket} = subscribe_and_join(socket_for(worker), "offers:lobby", %{})
      refute Enum.any?(offers, &(&1.offer_id == mock.id))

      :ok = Udo.Orders.send_offer(mock)
      refute_push "offer", %{mock: true}
    end

    test "a tester gets mock offers, and shops their own as the worker", %{tester: tester} do
      {:ok, _reply, _socket} = subscribe_and_join(socket_for(tester), "offers:lobby", %{})
      {:ok, mock} = Udo.Orders.create_mock_order(tester, "grocery")
      id = mock.id
      assert_push "offer", %{offer_id: ^id, mock: true}

      {:ok, _} = Picking.claim(mock.id, tester)
      assert {:ok, %{customer: %{}}, _socket} = subscribe_and_join(socket_for(tester), "order:#{mock.id}", %{})
    end
  end
end
