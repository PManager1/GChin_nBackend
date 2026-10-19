defmodule Udo.Orders.SelfieTest do
  # Not async: the private bucket is set in the app env.
  use Udo.DataCase, async: false

  import Ecto.Query
  import Udo.ChatFixtures, only: [user!: 0, user!: 2, image_upload: 1, image_upload: 3]
  import Udo.PickingFixtures

  alias Udo.Orders.Selfie
  alias Udo.Picking

  @moduletag :tmp_dir

  setup do
    prev = Application.get_env(:udo, :delivery_photos)
    Application.put_env(:udo, :delivery_photos, bucket: "test-private")
    on_exit(fn -> Application.put_env(:udo, :delivery_photos, prev || []) end)
    stub_bucket!([])
    {:ok, worker: provider!("Maria"), admin: admin!()}
  end

  # R2 stub: PUT/DELETE are reported as {:r2, method, key}; a list (GET .../objects) answers `keys`.
  defp stub_bucket!(keys) do
    test = self()

    Req.Test.stub(Udo.Upload.UploadImage, fn conn ->
      case String.split(conn.request_path, "/objects/", parts: 2) do
        [_, key] ->
          send(test, {:r2, conn.method, key})
          Req.Test.json(conn, %{success: true})

        [_list] ->
          prefix = Plug.Conn.fetch_query_params(conn).query_params["prefix"]
          send(test, {:r2_list, prefix})
          Req.Test.json(conn, %{success: true, result: for(k <- keys, String.starts_with?(k, prefix), do: %{key: k})})
      end
    end)
  end

  defp vp(user_id) do
    Repo.one(from p in "profiles", where: p.id == type(^user_id, :binary_id), select: p.verification_photos)
  end

  defp set_vp(user_id, map) do
    Repo.update_all(from(p in "profiles", where: p.id == type(^user_id, :binary_id)), set: [verification_photos: map])
  end

  defp mode!(mode, admin), do: :ok = Selfie.put_mode(mode, admin.id)

  describe "needed/2" do
    test "off: never; a pending request always", %{worker: w, admin: a} do
      assert Selfie.needed(w.id) == nil
      assert Selfie.needed(w.id, :reconnect) == nil

      :ok = Selfie.request(w.id, a.id)
      assert Selfie.needed(w.id) == "requested"
      assert Selfie.needed(w.id, :reconnect) == "requested"
    end

    test "first time: until one accepted selfie", %{worker: w, admin: a, tmp_dir: dir} do
      mode!("first_time", a)
      assert Selfie.needed(w.id) == "first_time"
      assert Selfie.needed(w.id, :reconnect) == "first_time"

      :ok = Selfie.save(w.id, image_upload(dir))
      assert Selfie.needed(w.id) == nil

      # A rejected one doesn't count (and the rejection asks again).
      :ok = Selfie.reject(w.id, a.id, "wall")
      assert Selfie.needed(w.id) == "requested"
    end

    test "every time: a fresh, unused selfie per go-online; never on a reconnect", %{worker: w, admin: a, tmp_dir: dir} do
      mode!("every_time", a)
      now = DateTime.utc_now()
      assert Selfie.needed(w.id, :going_online, now) == "every_time"
      assert Selfie.needed(w.id, :reconnect, now) == nil

      :ok = Selfie.save(w.id, image_upload(dir), now)
      assert Selfie.needed(w.id, :going_online, now) == nil
      # Too old after 10 minutes.
      assert Selfie.needed(w.id, :going_online, DateTime.add(now, 601)) == "every_time"

      :ok = Selfie.mark_used(w.id)
      assert Selfie.needed(w.id, :going_online, now) == "every_time"
      assert Selfie.needed(w.id, :reconnect, DateTime.add(now, 7_200)) == nil
    end
  end

  describe "save/3" do
    test "stores the file in the worker's folder and only its name on the profile; clears a request",
         %{worker: w, admin: a, tmp_dir: dir} do
      :ok = Selfie.request(w.id, a.id)
      :ok = Selfie.save(w.id, image_upload(dir))

      assert_received {:r2, "PUT", key}
      assert String.starts_with?(key, "Selfie/#{w.id}/")
      assert %{"selfies" => [%{"key" => ^key, "at" => _}], "selfie_requested_at" => nil} = vp(w.id)
    end

    test "never touches the ID photos", %{worker: w, admin: a, tmp_dir: dir} do
      set_vp(w.id, %{"front" => "f.jpg", "left" => "l.jpg", "right" => "r.jpg"})

      :ok = Selfie.save(w.id, image_upload(dir))
      :ok = Selfie.reject(w.id, a.id, "blurry")
      :ok = Selfie.mark_used(w.id)

      assert %{"front" => "f.jpg", "left" => "l.jpg", "right" => "r.jpg", "selfies" => [_]} = vp(w.id)
    end

    test "keeps the newest 30 and allows 5 an hour", %{worker: w, tmp_dir: dir} do
      old = DateTime.add(DateTime.utc_now(), -86_400)
      set_vp(w.id, %{"selfies" => for(i <- 1..30, do: %{"key" => "Selfie/#{w.id}/#{i}-a.jpg", "at" => DateTime.to_iso8601(old)})})

      for _ <- 1..5, do: assert(:ok = Selfie.save(w.id, image_upload(dir)))
      assert {:error, :rate_limited} = Selfie.save(w.id, image_upload(dir))

      assert length(vp(w.id)["selfies"]) == 30
    end

    test "refuses a non-image and a missing bucket", %{worker: w, tmp_dir: dir} do
      assert {:error, :not_an_image} = Selfie.save(w.id, image_upload(dir, "x", content_type: "text/plain"))
      Application.put_env(:udo, :delivery_photos, bucket: nil)
      assert {:error, :not_configured} = Selfie.save(w.id, image_upload(dir))
    end
  end

  describe "request/2 and reject/3" do
    test "a free online worker goes offline; a busy one stays online until the order leaves them",
         %{worker: w, admin: a} do
      :ok = Udo.Orders.set_online(w.id, true)
      Udo.Orders.subscribe_offers()
      :ok = Selfie.request(w.id, a.id)
      refute Udo.Orders.online?(w.id)
      assert_received {:selfie_required, id} when id == w.id

      busy = provider!("Busy")
      order = order!(user!())
      {:ok, _} = Picking.claim(order.id, busy)
      :ok = Udo.Orders.set_online(busy.id, true)
      :ok = Selfie.request(busy.id, a.id)
      assert Udo.Orders.online?(busy.id)

      # Released (any change that takes the order away): offline now.
      {:ok, _} = Picking.admin_set_status(order.id, "cancelled", a)
      refute Udo.Orders.online?(busy.id)
    end

    test "reject keeps who, when and why on the newest selfie", %{worker: w, admin: a, tmp_dir: dir} do
      :ok = Selfie.save(w.id, image_upload(dir))
      :ok = Selfie.reject(w.id, a.id, "  not a face  ")

      assert %{"selfies" => [%{"rejected_by" => by, "rejected_at" => _, "reject_note" => "not a face"}],
               "selfie_requested_by" => by} = vp(w.id)

      assert by == to_string(a.id)
    end
  end

  test "an order leaving a worker with no request changes nothing", %{worker: w, admin: a} do
    order = order!(user!())
    {:ok, _} = Picking.claim(order.id, w)
    :ok = Udo.Orders.set_online(w.id, true)
    {:ok, _} = Picking.admin_set_status(order.id, "cancelled", a)
    assert Udo.Orders.online?(w.id)
  end

  describe "cleanup" do
    test "purge_old deletes files over a year old and drops their entries", %{worker: w} do
      now = DateTime.utc_now()
      old_ms = DateTime.to_unix(DateTime.add(now, -400 * 86_400), :millisecond)
      new_ms = DateTime.to_unix(now, :millisecond)
      old_key = "Selfie/#{w.id}/#{old_ms}-aa.jpg"
      new_key = "Selfie/#{w.id}/#{new_ms}-bb.jpg"
      stub_bucket!([old_key, new_key])

      set_vp(w.id, %{
        "front" => "f.jpg",
        "selfies" => [
          %{"key" => new_key, "at" => DateTime.to_iso8601(now)},
          %{"key" => old_key, "at" => DateTime.to_iso8601(DateTime.add(now, -400 * 86_400))}
        ]
      })

      assert Selfie.purge_old(now) == 1
      assert_received {:r2, "DELETE", ^old_key}
      refute_received {:r2, "DELETE", ^new_key}
      assert %{"front" => "f.jpg", "selfies" => [%{"key" => ^new_key}]} = vp(w.id)
    end

    test "older/2 lists files the profile no longer keeps, newest first", %{worker: w} do
      keys = for ms <- [100, 200, 300, 400], do: "Selfie/#{w.id}/#{ms}-x.jpg"
      stub_bucket!(keys)
      kept = [%{"key" => Enum.at(keys, 3)}, %{"key" => Enum.at(keys, 2)}]

      assert {:ok, [%{"key" => k2}, %{"key" => k1}]} = Selfie.older(w.id, kept)
      assert [k1, k2] == Enum.take(keys, 2)
    end

    test "deleting the account deletes the worker's selfie files" do
      gone = user!("Gone", "Worker")
      key = "Selfie/#{gone.id}/1-a.jpg"
      stub_bucket!([key])

      assert :ok = Udo.Admin.AdminUsers.delete_user(gone.id)
      assert_received {:r2_list, prefix}
      assert prefix == "Selfie/#{gone.id}/"
      assert_received {:r2, "DELETE", ^key}
    end

    test "a user deleting their own account also deletes their selfie files" do
      gone = user!("Self", "Delete")
      key = "Selfie/#{gone.id}/1-a.jpg"
      stub_bucket!([key])

      assert :ok = Udo.Auth.delete_account(Udo.Repo.get!(Udo.Accounts.User, gone.id))
      assert_received {:r2, "DELETE", ^key}
    end
  end

  test "signed links open selfie files only with a valid token" do
    url = Selfie.signed_url("Selfie/abc/1-a.jpg")
    %URI{path: "/api/v1/delivery_photos/" <> key, query: query} = URI.parse(url)
    token = URI.decode_query(query)["t"]

    stub_bucket!([])
    assert {:error, :bad_token} = Udo.Upload.UploadImage.fetch_delivery_photo("Selfie/abc/2-b.jpg", token)
    assert {:error, :bad_key} = Udo.Upload.UploadImage.fetch_delivery_photo("Selfie/../x", Phoenix.Token.sign(UdoWeb.Endpoint, "delivery photo", "Selfie/../x"))
    assert key == "Selfie/abc/1-a.jpg"
  end

  test "normal profile loads skip verification_photos; the admin views still get the ID photos", %{worker: w} do
    set_vp(w.id, %{"front" => "f.jpg", "selfies" => [%{"key" => "Selfie/x/1-a.jpg"}]})

    assert Repo.get(Udo.Admin.AdminProfile, w.id).verification_photos == nil
    {:ok, {profile, _phone}} = Udo.Admin.AdminUsers.get_profile(w.id)
    assert profile.verification_photos == %{"front" => "f.jpg"}
  end
end
