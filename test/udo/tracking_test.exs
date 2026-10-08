defmodule Udo.TrackingTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 2]
  import Udo.PickingFixtures

  alias Udo.{Repo, Tracking}
  alias Udo.Orders.{Order, Status}
  alias Udo.Tracking.Geolog

  @t0 ~U[2026-10-08 12:00:00.000000Z]

  setup do
    worker = provider!("Maria")
    order = order!(user!("Priya", "Customer"), %{status: "picked"})
    order = order |> Order.pick_changeset(%{shopper_id: worker.id}) |> Repo.update!()
    {:ok, worker: worker, order: order}
  end

  defp point(at, extra \\ %{}) do
    {:ok, p} = Tracking.validate_point(Map.merge(%{"lat" => 38.9, "lng" => -77.03, "accuracy" => 8}, extra), at)
    p
  end

  test "only picked and in_transit are out for delivery" do
    statuses = ~w(pending placed confirmed accepted picking picked in_transit completed cancelled)
    assert Enum.filter(statuses, &Status.out_for_delivery?/1) == ~w(picked in_transit)
  end

  describe "validate_point/2" do
    test "drops 0,0, out-of-range and imprecise fixes" do
      assert {:error, "invalid"} = Tracking.validate_point(%{"lat" => 0, "lng" => 0, "accuracy" => 5})
      assert {:error, "invalid"} = Tracking.validate_point(%{"lat" => 91, "lng" => 1, "accuracy" => 5})
      assert {:error, "invalid"} = Tracking.validate_point(%{"lat" => "38.9", "lng" => 1, "accuracy" => 5})
      assert {:error, "accuracy"} = Tracking.validate_point(%{"lat" => 38.9, "lng" => -77.0, "accuracy" => 80})
      assert {:error, "accuracy"} = Tracking.validate_point(%{"lat" => 38.9, "lng" => -77.0})
      assert {:error, "accuracy"} = Tracking.validate_point(%{"lat" => 38.9, "lng" => -77.0, "accuracy" => -1})
    end

    test "uses the server's time; the phone's is kept apart, and -1 heading/speed mean unknown" do
      p = point(@t0, %{"client_at" => "2020-01-01T00:00:00Z", "heading" => -1, "speed" => 4.2})
      assert p.at == @t0
      assert p.client_at == ~U[2020-01-01 00:00:00Z]
      assert p.heading == nil
      assert p.speed == 4.2
    end
  end

  describe "maybe_log/4" do
    test "one row per 20s however often points arrive", %{order: order, worker: worker} do
      # Every 5s for 65s, threading last_logged_at the way the channel does.
      Enum.reduce(0..65//5, nil, fn s, last ->
        case Tracking.maybe_log(order.id, worker.id, point(DateTime.add(@t0, s, :second)), last) do
          {:logged, at} -> at
          :skipped -> last
        end
      end)

      assert Enum.map(Tracking.list_path(order.id), &DateTime.diff(&1.at, @t0)) == [0, 20, 40, 60]
    end

    test "stops once the order isn't out for delivery or belongs to someone else", %{order: order, worker: worker} do
      assert {:ended, "picked"} = Tracking.maybe_log(order.id, provider!("Other").id, point(@t0), nil)

      order |> Order.pick_changeset(%{status: "completed"}) |> Repo.update!()
      assert {:ended, "completed"} = Tracking.maybe_log(order.id, worker.id, point(@t0), nil)
      assert Repo.aggregate(Geolog, :count) == 0
    end
  end

  test "last_point/2 only returns the current shopper's point", %{order: order, worker: worker} do
    {:logged, _} = Tracking.maybe_log(order.id, worker.id, point(@t0, %{"heading" => 90}), nil)

    assert %{lat: 38.9, heading: 90.0, at: @t0} = Tracking.last_point(order.id, worker.id)
    assert Tracking.last_point(order.id, provider!("Next").id) == nil
    assert Tracking.last_point(order.id, nil) == nil
  end

  test "prune/2 deletes points past the retention window", %{order: order, worker: worker} do
    {:logged, _} = Tracking.maybe_log(order.id, worker.id, point(@t0), nil)
    {:logged, _} = Tracking.maybe_log(order.id, worker.id, point(DateTime.add(@t0, 91 * 86_400)), nil)

    assert Tracking.prune(90, DateTime.add(@t0, 181 * 86_400)) == 1
    assert length(Tracking.list_path(order.id)) == 1
  end

  test "deleting the worker keeps the delivery history", %{order: order, worker: worker} do
    {:logged, _} = Tracking.maybe_log(order.id, worker.id, point(@t0), nil)

    # Clear the order's shopper first; only the geolog FK is under test here.
    order |> Order.pick_changeset(%{shopper_id: nil}) |> Repo.update!()
    Repo.delete!(worker)

    assert [%Geolog{worker_id: nil}] = Repo.all(Geolog)
  end
end
