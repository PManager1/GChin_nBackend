defmodule UdoWeb.Api.WorkerSelfieControllerTest do
  # Not async: the private bucket and the selfie mode are global.
  use UdoWeb.ConnCase, async: false

  import Udo.PickingFixtures

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  setup do
    {:ok, worker: provider!("Maria")}
  end

  @tag :tmp_dir
  test "going online can need a selfie first (409); the selfie upload lets them on", %{conn: conn, worker: worker, tmp_dir: dir} do
    prev = Application.get_env(:udo, :delivery_photos)
    Application.put_env(:udo, :delivery_photos, bucket: "test-private")
    on_exit(fn -> Application.put_env(:udo, :delivery_photos, prev || []) end)
    Udo.ChatFixtures.stub_r2!()
    :ok = Udo.Orders.Selfie.put_mode("every_time", worker.id)

    assert %{"error" => "selfie_required", "reason" => "every_time"} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(409)

    refute Udo.Orders.online?(worker.id)

    assert %{"error" => "not_an_image"} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/selfie", %{image: Udo.ChatFixtures.image_upload(dir, "x", content_type: "text/plain")})
             |> json_response(422)

    assert %{"ok" => true} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/selfie", %{image: Udo.ChatFixtures.image_upload(dir)}) |> json_response(200)

    assert %{"is_online" => true} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(200)

    # Already online: the app re-sending it (a reconnect) isn't asked again.
    assert %{"is_online" => true} =
             conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(200)

    # An admin request: GET tells the app, going online is refused, going offline always works.
    :ok = Udo.Orders.Selfie.request(worker.id, worker.id)

    assert %{"is_online" => false, "selfie_required" => "requested"} =
             conn |> authed(worker) |> get(~p"/api/v1/worker/online") |> json_response(200)

    assert conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: true}) |> json_response(409)
    assert %{"is_online" => false} = conn |> authed(worker) |> post(~p"/api/v1/worker/online", %{is_online: false}) |> json_response(200)
  end
end
