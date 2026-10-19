defmodule UdoWeb.Api.AuthControllerMTest do
  # Not async: the SMS limits live in one shared ETS table.
  use UdoWeb.ConnCase

  import Ecto.Query
  import Phoenix.LiveViewTest, only: [render_component: 2]
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Accounts.UserToken
  alias Udo.Auth.LoginToken

  setup do
    Udo.Auth.reset_rate_limits()
    :ok
  end

  # Supabase /auth/v1/otp answers 200; tells the test which number it was asked to text.
  defp stub_supabase do
    test = self()

    Req.Test.stub(Udo.Auth.SupabaseClient, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:supabase_otp, Jason.decode!(body)["phone"]})
      Req.Test.json(conn, %{})
    end)
  end

  defp send_otp(conn, phone, ip \\ "203.0.113.7") do
    conn
    |> put_req_header("x-forwarded-for", "10.0.0.1, #{ip}")
    |> post(~p"/api/v1/auth/send-otp", %{mode: "phone", identifier: phone})
  end

  describe "send-otp limits" do
    test "5 codes per phone per hour, then 429 with an honest message", %{conn: conn} do
      stub_supabase()

      for _ <- 1..5, do: assert(send_otp(conn, "202-555-0101") |> json_response(200))
      assert %{"success" => false, "message" => "Too many codes. Please try again in an hour."} =
               send_otp(conn, "202-555-0101") |> json_response(429)

      # A different number is not affected.
      assert send_otp(conn, "202-555-0102") |> json_response(200)
    end

    test "1 code a minute per phone; a blocked resend doesn't use up the hour", %{conn: conn} do
      stub_supabase()
      Application.put_env(:udo, :otp_per_minute, 1)
      on_exit(fn -> Application.put_env(:udo, :otp_per_minute, 100) end)

      assert send_otp(conn, "202-555-0103") |> json_response(200)
      assert send_otp(conn, "202-555-0103") |> json_response(429)
      # Another phone has its own count.
      assert send_otp(conn, "202-555-0104") |> json_response(200)

      # The blocked try wasn't counted: 4 of the 5 hourly texts are still left.
      Application.put_env(:udo, :otp_per_minute, 100)
      for _ <- 1..4, do: assert(send_otp(conn, "202-555-0103") |> json_response(200))
      assert send_otp(conn, "202-555-0103") |> json_response(429)
    end

    test "10 codes per IP per hour (the last x-forwarded-for entry), then 429", %{conn: conn} do
      stub_supabase()

      for n <- 1..10, do: assert(send_otp(conn, "20255501#{10 + n}") |> json_response(200))
      assert send_otp(conn, "2025550199") |> json_response(429)

      # Another client IP still gets through; a faked first entry doesn't help.
      assert send_otp(conn, "2025550198", "198.51.100.4") |> json_response(200)
    end

    test "non-US numbers get 400 and no text is sent", %{conn: conn} do
      stub_supabase()

      assert %{"message" => "Please use a US phone number."} =
               send_otp(conn, "+447700900123") |> json_response(400)

      refute_received {:supabase_otp, _}
    end

    test "a US number is sent to Supabase in E.164", %{conn: conn} do
      stub_supabase()

      send_otp(conn, "202-555-0177")
      assert_received {:supabase_otp, "+12025550177"}
    end
  end

  test "verify-otp refuses an unknown mode without crashing", %{conn: conn} do
    conn = post(conn, ~p"/api/v1/auth/verify-otp", %{mode: "nope", identifier: "x", code: "1"})
    assert json_response(conn, 422)["success"] == false
  end

  describe "wrong code limit" do
    defp verify_otp(conn, phone, code),
      do: post(conn, ~p"/api/v1/auth/verify-otp", %{mode: "phone", identifier: phone, code: code})

    test "after 5 wrong codes even the right one is refused, without asking Supabase", %{conn: conn} do
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => {403, %{"error_code" => "otp_expired"}}})

      for _ <- 1..5, do: assert(verify_otp(conn, "2025550131", "000000") |> json_response(422))
      for _ <- 1..5, do: assert_received({:supabase, "POST", "/auth/v1/verify", _, _})

      # Now the "right" code: refused before Supabase is called.
      assert %{"message" => "Too many wrong codes. Please try again in an hour."} =
               verify_otp(conn, "2025550131", "123456") |> json_response(429)

      refute_received {:supabase, _, _, _, _}

      # Another phone is not affected.
      assert verify_otp(conn, "2025550132", "000000") |> json_response(422)
      assert_received {:supabase, "POST", "/auth/v1/verify", _, _}
    end

    test "the checkout phone step has the same limit", %{conn: conn} do
      b = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate()})
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => {403, %{"error_code" => "otp_expired"}}})

      for _ <- 1..5 do
        assert conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550133", code: "0"}) |> json_response(422)
      end

      assert %{"message" => "Too many wrong codes" <> _} =
               conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550133", code: "1"}) |> json_response(429)
    end
  end

  test "a brand-new phone signup still saves the phone" do
    id = Ecto.UUID.generate()
    user = Udo.Auth.find_or_create_user(:phone, "+12025550142", id)

    assert user.id == id
    assert Udo.Repo.get!(Udo.Accounts.User, id).phone == "+12025550142"
  end

  test "PATCH /profile saves the name but never the phone or email", %{conn: conn} do
    user = user!()
    token = Udo.Accounts.generate_user_session_token(user)

    conn
    |> put_req_header("authorization", "Bearer " <> token)
    |> patch(~p"/api/v1/profile", %{first_name: "Bo", phone: "+12025550000", email: "x@y.z"})

    saved = Udo.Accounts.get_user_with_profile(user.id)
    assert saved.phone == user.phone
    assert saved.email == nil
    assert saved.profile.first_name == "Bo"
  end

  describe "login tokens" do
    defp login_token!(user, seconds_from_now) do
      token = "lt-#{System.unique_integer([:positive])}"
      expires_at = DateTime.utc_now() |> DateTime.add(seconds_from_now) |> DateTime.truncate(:second)
      Udo.Repo.insert!(%LoginToken{token: token, user_id: user.id, expires_at: expires_at})
      token
    end

    test "a fresh one works once" do
      user = user!()
      token = login_token!(user, 60)

      assert {:ok, %{id: id}} = Udo.Auth.exchange_login_token(token)
      assert id == user.id
      assert {:error, :invalid_token} = Udo.Auth.exchange_login_token(token)
    end

    test "an expired one is refused and removed" do
      token = login_token!(user!(), -1)

      assert {:error, :expired_token} = Udo.Auth.exchange_login_token(token)
      refute Udo.Repo.get_by(LoginToken, token: token)
    end
  end

  describe "sessions" do
    defp set_expiry(token, days) do
      at = DateTime.utc_now() |> DateTime.add(days, :day) |> DateTime.truncate(:second)
      Udo.Repo.update_all(from(t in UserToken, where: t.token == ^token), set: [expires_at: at])
    end

    defp expiry(token), do: Udo.Repo.get_by!(UserToken, token: token).expires_at

    test "using a session pushes its expiry back to 90 days" do
      user = user!()
      token = Udo.Accounts.generate_user_session_token(user)
      set_expiry(token, 10)

      assert %{id: id} = Udo.Accounts.get_user_by_session_token(token)
      assert id == user.id
      assert DateTime.diff(expiry(token), DateTime.utc_now(), :day) in 89..90
    end

    test "an expired session does not log in" do
      token = Udo.Accounts.generate_user_session_token(user!())
      set_expiry(token, -1)

      refute Udo.Accounts.get_user_by_session_token(token)
    end

    test "logout deletes the token row", %{conn: conn} do
      token = Udo.Accounts.generate_user_session_token(user!())

      conn |> put_req_header("authorization", "Bearer " <> token) |> post("/api/auth/logout")

      refute Udo.Repo.get_by(UserToken, token: token)
      refute Udo.Accounts.get_user_by_session_token(token)
    end
  end

  # ==== Google / Apple sign-in ====

  describe "the /admin on/off switch" do
    test "on by default; off hides the buttons and the browser flow" do
      assert Udo.Auth.social_enabled?()
      assert build_conn() |> get(~p"/api/v1/appconfig") |> json_response(200) |> Map.fetch!("socialLogin") == true

      {:ok, _} = Udo.Auth.set_social_enabled(false)
      refute Udo.Auth.social_enabled?()
      assert build_conn() |> get(~p"/api/v1/appconfig") |> json_response(200) |> Map.fetch!("socialLogin") == false
      refute render_component(&UdoWeb.SigninModal.social_buttons/1, %{}) =~ "Continue with Google"
      assert build_conn() |> get("/auth/oauth/google") |> response(404)

      {:ok, _} = Udo.Auth.set_social_enabled(true)
      assert Udo.Auth.social_enabled?()
    end

    test "an admin flips it on /admin" do
      admin = Udo.PickingFixtures.admin!()
      conn = init_test_session(build_conn(), %{"user_token" => Udo.Accounts.generate_user_session_token(admin)})
      {:ok, view, html} = Phoenix.LiveViewTest.live(conn, ~p"/admin")

      assert html =~ "Google &amp; Apple login"
      Phoenix.LiveViewTest.render_click(view, "toggle_social_login")
      refute Udo.Auth.social_enabled?()
      Phoenix.LiveViewTest.render_click(view, "toggle_social_login")
      assert Udo.Auth.social_enabled?()
    end
  end

  # Fake Supabase: routes keyed by {method, path}; every call is reported to the test.
  defp stub_supabase_routes(routes) do
    test = self()

    Req.Test.stub(Udo.Auth.SupabaseClient, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:supabase, conn.method, conn.request_path, conn.query_string, body})

      case Map.get(routes, {conn.method, conn.request_path}) do
        {status, json} -> conn |> Plug.Conn.put_status(status) |> Req.Test.json(json)
        nil -> conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{})
      end
    end)
  end

  defp sb_session(id, extra \\ %{}) do
    Map.merge(
      %{
        "access_token" => "at-#{id}",
        "refresh_token" => "rt-#{id}",
        "user" => %{
          "id" => id,
          "email" => "ann@example.com",
          "user_metadata" => %{"full_name" => "Ann Lee"},
          "identities" => [%{"identity_id" => "iid-g", "provider" => "google"}]
        }
      },
      extra
    )
  end

  defp sql!(sql, params), do: Udo.Repo.query!(sql, params)
  defp uuid, do: Ecto.UUID.bingenerate()
  defp dump(id), do: Ecto.UUID.dump!(id)

  defp authed(conn, user),
    do: put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))

  describe "native Apple (iOS)" do
    test "first login makes our user with Supabase's id and saves the name; second login is the same user", %{conn: conn} do
      id = Ecto.UUID.generate()
      stub_supabase_routes(%{{"POST", "/auth/v1/token"} => {200, sb_session(id)}})

      body =
        conn
        |> post(~p"/api/v1/auth/id-token", %{provider: "apple", id_token: "idt", nonce: "n", first_name: "Ann"})
        |> json_response(200)

      assert body["user_id"] == id
      assert Udo.Accounts.get_user_by_session_token(body["session_token"]).id == id
      assert Udo.Accounts.get_user_with_profile(id).profile.first_name == "Ann"
      assert_received {:supabase, "POST", "/auth/v1/token", "grant_type=id_token", _}

      assert post(conn, ~p"/api/v1/auth/id-token", %{provider: "apple", id_token: "idt", nonce: "n"})
             |> json_response(200)
             |> Map.fetch!("user_id") == id
    end

    test "Supabase's real reason is logged, not just its short code", %{conn: conn} do
      stub_supabase_routes(%{
        {"POST", "/auth/v1/token"} =>
          {400, %{"error" => "invalid request", "error_description" => "Unacceptable audience in id_token: [com.udonowapp.app]"}}
      })

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert conn
                 |> post(~p"/api/v1/auth/id-token", %{provider: "apple", id_token: "idt", nonce: "n"})
                 |> json_response(401)
        end)

      assert log =~ "[supabase] token id_token failed: 400 Unacceptable audience in id_token: [com.udonowapp.app]"
    end

    test "a rejected token is a 401", %{conn: conn} do
      stub_supabase_routes(%{{"POST", "/auth/v1/token"} => {400, %{"error_code" => "bad_jwt"}}})

      assert post(conn, ~p"/api/v1/auth/id-token", %{provider: "apple", id_token: "x", nonce: "n"})
             |> json_response(401)
    end
  end

  describe "browser flow" do
    test "web: start → Supabase → callback signs in and returns to the page", %{conn: conn} do
      id = Ecto.UUID.generate()
      stub_supabase_routes(%{{"POST", "/auth/v1/token"} => {200, sb_session(id)}})

      conn = get(conn, "/auth/oauth/google?return_to=/checkout")
      location = redirected_to(conn, 302)
      assert location =~ "/auth/v1/authorize?"
      assert location =~ "provider=google"
      assert location =~ "code_challenge_method=s256"
      # Must be our own callback: Supabase only honours it if it's in its Redirect URLs list.
      query = location |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
      assert query["redirect_to"] == UdoWeb.Endpoint.url() <> "/auth/oauth/callback"

      conn = conn |> recycle() |> get("/auth/oauth/callback?code=abc")
      assert redirected_to(conn) == "/checkout?signed_in=google"
      assert Udo.Accounts.get_user_by_session_token(get_session(conn, :user_token)).id == id

      assert_received {:supabase, "POST", "/auth/v1/token", "grant_type=pkce", sent}
      assert %{"auth_code" => "abc", "code_verifier" => _} = Jason.decode!(sent)
    end

    test "web: with no return_to, a restaurant owner lands on /merchant (like a phone login)", %{conn: conn} do
      id = Ecto.UUID.generate()
      stub_supabase_routes(%{{"POST", "/auth/v1/token"} => {200, sb_session(id)}})

      # First login makes the user; not an owner yet, so the home page.
      conn = get(conn, "/auth/oauth/google")
      assert conn |> recycle() |> get("/auth/oauth/callback?code=abc") |> redirected_to() == "/?signed_in=google"

      Udo.Repo.insert!(%Udo.Brands.Brand{id: Udo.Brands.Brand.new_id(), name: "Pho", brand_type: "restaurant", is_active: false, owner_user_id: id})

      conn = build_conn() |> get("/auth/oauth/google")
      assert conn |> recycle() |> get("/auth/oauth/callback?code=abc") |> redirected_to() == "/merchant?signed_in=google"
    end

    test "app: the deep link only works with the app's own secret", %{conn: conn} do
      id = Ecto.UUID.generate()
      stub_supabase_routes(%{{"POST", "/auth/v1/token"} => {200, sb_session(id)}})
      verifier = Udo.Auth.new_pkce_verifier()

      conn = get(conn, "/auth/oauth/google?client=ac&app_challenge=#{Udo.Auth.pkce_challenge(verifier)}")
      conn = conn |> recycle() |> get("/auth/oauth/callback?code=abc")
      "birdyac://auth?" <> query = redirected_to(conn)
      %{"login_token" => token, "method" => "google"} = URI.decode_query(query)

      # A thief with the link but not the secret gets nothing.
      assert build_conn() |> post(~p"/api/v1/auth/exchange", %{login_token: token, app_verifier: "stolen"}) |> json_response(401)

      body = build_conn() |> post(~p"/api/v1/auth/exchange", %{login_token: token, app_verifier: verifier}) |> json_response(200)
      assert body["user_id"] == id
    end

    test "an app login without a challenge, or an unknown client, never reaches Supabase", %{conn: conn} do
      stub_supabase_routes(%{})

      assert "birdyac://auth?error=" <> _ = conn |> get("/auth/oauth/google?client=ac") |> redirected_to()
      assert conn |> get("/auth/oauth/google?client=evil") |> redirected_to() == "/"
      assert conn |> get("/auth/oauth/facebook") |> response(404)
      refute_received {:supabase, _, _, _, _}
    end

    test "cancelling at Google returns with a message", %{conn: conn} do
      stub_supabase_routes(%{})
      conn = get(conn, "/auth/oauth/google")
      conn = conn |> recycle() |> get("/auth/oauth/callback?error=access_denied&error_description=cancelled")
      assert redirected_to(conn) == "/"
    end
  end

  describe "checkout phone step" do
    defp google_user!, do: Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate()})

    defp verify_route(owner_id),
      do: {200, %{"access_token" => "at", "refresh_token" => "rt-#{owner_id}", "user" => %{"id" => owner_id, "phone" => "12025550160"}}}

    test "a free phone is saved on this account (Supabase's leftover user is removed first)", %{conn: conn} do
      b = google_user!()
      leftover = Ecto.UUID.generate()

      stub_supabase_routes(%{
        {"POST", "/auth/v1/otp"} => {200, %{}},
        {"POST", "/auth/v1/verify"} => verify_route(leftover),
        {"DELETE", "/auth/v1/admin/users/#{leftover}"} => {200, %{}},
        {"PUT", "/auth/v1/admin/users/#{b.id}"} => {200, %{}}
      })

      assert conn |> authed(b) |> post(~p"/api/v1/auth/phone/send", %{phone: "202-555-0160"}) |> json_response(200)

      assert %{"status" => "saved", "phone" => "+12025550160"} =
               conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "123456"}) |> json_response(200)

      assert Udo.Repo.get!(Udo.Accounts.User, b.id).phone == "+12025550160"
      # Delete the leftover before giving the phone to B (Supabase phones are unique).
      assert_received {:supabase, "DELETE", "/auth/v1/admin/users/" <> ^leftover, _, _}
      assert_received {:supabase, "PUT", _, _, put_body}
      assert %{"phone" => "+12025550160", "phone_confirm" => true} = Jason.decode!(put_body)
    end

    test "no code, no phone: a wrong code saves nothing", %{conn: conn} do
      b = google_user!()
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => {403, %{"error_code" => "otp_expired"}}})

      assert conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "000000"}) |> json_response(422)
      assert Udo.Repo.get!(Udo.Accounts.User, b.id).phone == nil
    end

    test "the phone is account A's and B is empty: B moves into A and is deleted", %{conn: conn} do
      a = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550160"})
      b = google_user!()
      b_session = Udo.Accounts.generate_user_session_token(b)
      {:ok, _} = Udo.Devices.register(b, b_session, "device-1", "ios", "udo")

      cart = Udo.Carts.get_or_create_cart(b.id, "brand-1", "Store", nil)

      Udo.Repo.insert!(%Udo.Carts.CartItem{
        cart_id: cart.id, product_key: "p1", product_id: "p1", name: "Milk", description: "", price: Decimal.new("3.49"), image_url: "", quantity: 2
      })

      stub_supabase_routes(%{
        {"POST", "/auth/v1/verify"} => verify_route(a.id),
        {"GET", "/auth/v1/admin/users/#{b.id}"} => {200, sb_session(b.id)["user"]},
        {"DELETE", "/auth/v1/admin/users/#{b.id}"} => {200, %{}}
      })

      verify =
        conn
        |> put_req_header("authorization", "Bearer " <> b_session)
        |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "123456"})
        |> json_response(200)

      assert verify["status"] == "belongs_to_other"
      assert verify["message"] =~ "We'll use that one"

      merged =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> b_session)
        |> post(~p"/api/v1/auth/phone/merge", %{merge_token: verify["merge_token"]})
        |> json_response(200)

      assert %{"status" => "merged", "user_id" => a_id, "session_token" => a_session} = merged
      assert a_id == a.id
      assert Udo.Accounts.get_user_by_session_token(a_session).id == a.id

      refute Udo.Repo.get(Udo.Accounts.User, b.id)
      a_cart = Udo.Repo.preload(Udo.Carts.get_or_create_cart(a.id, "brand-1"), :items, force: true)
      assert [%{name: "Milk", quantity: 2}] = a_cart.items
      assert Udo.Repo.get_by!(Udo.Devices.DeviceToken, token: "device-1").user_id == a.id
      assert Udo.Auth.link_pending(a.id) == "google"
      assert_received {:supabase, "DELETE", "/auth/v1/admin/users/" <> _, _, _}
    end

    test "B already has data: nothing is deleted, the user still lands in A", %{conn: conn} do
      a = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550160"})
      b = google_user!()
      Udo.Repo.insert!(%Udo.Address{user_id: b.id, display: "1 Main St", address_type: "home"})
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => verify_route(a.id)})

      %{"merge_token" => token} =
        conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "1"}) |> json_response(200)

      assert %{"status" => "kept_both", "user_id" => a_id, "message" => "Your other account has data" <> _} =
               conn |> authed(b) |> post(~p"/api/v1/auth/phone/merge", %{merge_token: token}) |> json_response(200)

      assert a_id == a.id
      assert Udo.Repo.get(Udo.Accounts.User, b.id)
      refute_received {:supabase, "DELETE", _, _, _}
    end

    test "B is a shopper (provider): kept both, nothing deleted", %{conn: conn} do
      a = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550160"})
      b = google_user!()
      Udo.Repo.insert!(%Udo.Admin.AdminProfile{id: b.id, is_provider: true})
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => verify_route(a.id)})

      %{"merge_token" => token} =
        conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "1"}) |> json_response(200)

      assert %{"status" => "kept_both"} =
               conn |> authed(b) |> post(~p"/api/v1/auth/phone/merge", %{merge_token: token}) |> json_response(200)

      assert Udo.Repo.get(Udo.Accounts.User, b.id)
    end

    test "not empty: any row in a linked table (e.g. a habit) keeps the account" do
      b = google_user!()
      assert Udo.Auth.account_empty?(b)

      sql!("insert into habits (id, user_id, activity_type, timestamp, inserted_at, updated_at) values ($1, $2, 'walk', now(), now(), now())", [
        uuid(),
        dump(b.id)
      ])

      refute Udo.Auth.account_empty?(b)
    end

    test "not empty: a check that errors counts as not empty" do
      b = google_user!()
      # A stand-in "favorites" (an old BK table, not in the test DB) whose read fails.
      # Rolled back with the test's sandbox transaction.
      sql!("create view public.favorites as select (1 / (g - 1))::text as user_id from generate_series(1, 1) g", [])

      ExUnit.CaptureLog.capture_log(fn -> refute Udo.Auth.account_empty?(b) end)
    end

    test "changing phone in settings to someone else's number is refused", %{conn: conn} do
      a = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550160"})
      b = google_user!()
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => verify_route(a.id)})

      assert %{"message" => "This number is used by another account."} =
               conn
               |> authed(b)
               |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "1", purpose: "change"})
               |> json_response(409)
    end

    test "a merge token only works for the account it was made for", %{conn: conn} do
      a = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate(), phone: "+12025550160"})
      b = google_user!()
      stub_supabase_routes(%{{"POST", "/auth/v1/verify"} => verify_route(a.id)})

      %{"merge_token" => token} =
        conn |> authed(b) |> post(~p"/api/v1/auth/phone/verify", %{phone: "2025550160", code: "1"}) |> json_response(200)

      assert conn |> authed(user!()) |> post(~p"/api/v1/auth/phone/merge", %{merge_token: token}) |> json_response(422)
    end

    test "payment can't start before the phone step" do
      assert Udo.Payments.Checkout.start(google_user!(), %{"brand_id" => "brand-1"}) == {:error, :phone_required}
    end
  end

  describe "connected logins" do
    test "removing the last way to log in is refused", %{conn: conn} do
      b = Udo.Repo.insert!(%Udo.Accounts.User{id: Ecto.UUID.generate()})
      stub_supabase_routes(%{{"GET", "/auth/v1/admin/users/#{b.id}"} => {200, sb_session(b.id)["user"]}})

      assert %{"google" => true, "apple" => false, "phone" => false} =
               conn |> authed(b) |> get(~p"/api/v1/auth/logins") |> json_response(200)

      assert conn |> authed(b) |> delete(~p"/api/v1/auth/logins/google") |> json_response(409)
    end

    test "removing one needs a phone check in the last 15 minutes", %{conn: conn} do
      user = user!()
      stub_supabase_routes(%{{"GET", "/auth/v1/admin/users/#{user.id}"} => {200, sb_session(user.id)["user"]}})

      assert %{"message" => "needs_phone_check"} =
               conn |> authed(user) |> delete(~p"/api/v1/auth/logins/google") |> json_response(403)
    end
  end

  describe "delete account" do
    import Udo.PickingFixtures, only: [order!: 2]

    test "works with past orders: the order stays for our records, the user is gone", %{conn: conn} do
      user = user!()
      order = order!(user, %{status: "completed"})
      stub_supabase_routes(%{{"DELETE", "/auth/v1/admin/users/#{user.id}"} => {200, %{}}, {"GET", "/auth/v1/admin/users/#{user.id}"} => {200, %{"id" => user.id}}})

      assert conn |> authed(user) |> delete(~p"/api/v1/account", %{confirm: "DELETE"}) |> json_response(200)

      refute Udo.Repo.get(Udo.Accounts.User, user.id)
      assert Udo.Repo.get!(Udo.Orders.Order, order.id).user_id == nil
      assert_received {:supabase, "DELETE", _, _, _}
    end

    test "works with a row in every table that points at the user", %{conn: conn} do
      Udo.CatalogFixtures.store!(%{id: "brand-1", name: "Store"})
      user = user!()
      other = user!()
      session = Udo.Accounts.generate_user_session_token(user)
      %{id: token_id} = Udo.Repo.get_by!(UserToken, token: session)
      as_customer = order!(user, %{status: "completed"})
      as_shopper = order!(other, %{status: "completed", shopper_id: user.id})
      order_id = dump(as_customer.id)

      for {sql, params} <- [
            {"insert into messages (id, order_id, sender_id, recipient_id, reported_by_id, sender_role, body, inserted_at, updated_at) values ($1, $2, $3, $3, $3, 'customer', 'hi', now(), now())",
             [uuid(), order_id, dump(user.id)]},
            {"insert into order_tracking_geologs (id, order_id, worker_id, latitude, longitude, recorded_at, inserted_at) values ($1, $2, $3, 38.9, -77.0, now(), now())",
             [uuid(), order_id, dump(user.id)]},
            {"insert into zone_interests (id, user_id, area_key, inserted_at, updated_at) values ($1, $2, 'dc', now(), now())", [uuid(), dump(user.id)]},
            {"insert into habits (id, user_id, activity_type, timestamp, inserted_at, updated_at) values ($1, $2, 'walk', now(), now(), now())", [uuid(), dump(user.id)]},
            {"insert into spanish_words (id, user_id, english, spanish, inserted_at, updated_at) values ($1, $2, 'milk', 'leche', now(), now())", [uuid(), dump(user.id)]},
            {"insert into search_queries (user_id, query, normalized_query, last_used_at, inserted_at, updated_at) values ($1, 'Milk', 'milk', now(), now(), now())", [dump(user.id)]},
            {"insert into search_brand_visits (user_id, brand_id, last_visited_at, inserted_at, updated_at) values ($1, 'brand-1', now(), now(), now())", [dump(user.id)]},
            {"insert into device_tokens (id, user_id, user_token_id, token, platform, app, inserted_at, updated_at) values ($1, $2, $3, 'dev-1', 'ios', 'udo', now(), now())",
             [uuid(), dump(user.id), dump(token_id)]}
          ],
          do: sql!(sql, params)

      Udo.Repo.insert!(%Udo.Address{user_id: user.id, display: "1 Main St", address_type: "home"})
      Udo.Carts.get_or_create_cart(user.id, "brand-1", "Store", nil)
      stub_supabase_routes(%{{"DELETE", "/auth/v1/admin/users/#{user.id}"} => {200, %{}}})

      assert conn |> authed(user) |> delete(~p"/api/v1/account", %{confirm: "DELETE"}) |> json_response(200)

      refute Udo.Repo.get(Udo.Accounts.User, user.id)
      # Records stay, pointing at no one.
      assert Udo.Repo.get!(Udo.Orders.Order, as_customer.id).user_id == nil
      assert Udo.Repo.get!(Udo.Orders.Order, as_shopper.id).shopper_id == nil
      assert [[nil, nil, nil]] = sql!("select sender_id, recipient_id, reported_by_id from messages where order_id = $1", [order_id]).rows
      assert [[nil]] = sql!("select worker_id from order_tracking_geologs where order_id = $1", [order_id]).rows
    end

    test "if our database refuses, nothing else is touched and the user is told to retry", %{conn: _conn} do
      user = user!()
      Udo.Repo.insert!(%Udo.Accounts.Profile{id: user.id, stripe_customer_id: "cus_1"})
      Mox.expect(Udo.PaymentsMock, :delete_customer, 0, fn _ -> :ok end)
      test = self()
      Req.Test.stub(Udo.Auth.Apple, fn conn -> send(test, {:apple, conn.request_path}) && Req.Test.json(conn, %{}) end)
      stub_supabase_routes(%{})

      refuse = fn _id -> raise %Postgrex.Error{message: "refused"} end

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert Udo.Auth.delete_account(user, delete_rows: refuse, apple_refresh_token: "rt") == {:error, :delete_failed}
        end)

      assert log =~ "weren't deleted"
      assert Udo.Repo.get(Udo.Accounts.User, user.id)
      refute_received {:supabase, "DELETE", _, _, _}
      refute_received {:apple, _}
      Mox.verify!()
    end

    test "a Supabase clean-up failure still deletes us, and logs [delete_cleanup] at error level", %{conn: conn} do
      user = user!()
      stub_supabase_routes(%{{"DELETE", "/auth/v1/admin/users/#{user.id}"} => {500, %{}}})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert conn |> authed(user) |> delete(~p"/api/v1/account", %{confirm: "DELETE"}) |> json_response(200)
        end)

      assert log =~ "[error]"
      assert log =~ "[delete_cleanup] supabase failed user=#{user.id}"
      refute Udo.Repo.get(Udo.Accounts.User, user.id)
    end

    test "blocked during an active order", %{conn: conn} do
      user = user!()
      order!(user, %{status: "in_transit"})

      assert %{"message" => "You can delete your account after your current order is delivered."} =
               conn |> authed(user) |> delete(~p"/api/v1/account", %{confirm: "DELETE"}) |> json_response(409)

      assert Udo.Repo.get(Udo.Accounts.User, user.id)
    end

    test "Apple users: our Apple access is revoked with a signed client secret", %{conn: conn} do
      key = :public_key.generate_key({:namedCurve, :secp256r1})
      pem = :public_key.pem_encode([:public_key.pem_entry_encode(:ECPrivateKey, key)])
      previous = Application.get_env(:udo, :apple)
      on_exit(fn -> Application.put_env(:udo, :apple, previous || []) end)
      Application.put_env(:udo, :apple, team_id: "TEAM", key_id: "KEY", private_key: pem, services_id: "com.svc", bundle_ids: ["com.udonowapp.app"])

      test = self()

      Req.Test.stub(Udo.Auth.Apple, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:apple, conn.request_path, URI.decode_query(body)})
        Req.Test.json(conn, if(conn.request_path == "/auth/token", do: %{"refresh_token" => "apple-rt"}, else: %{}))
      end)

      user = user!()
      stub_supabase_routes(%{{"DELETE", "/auth/v1/admin/users/#{user.id}"} => {200, %{}}})

      assert conn
             |> authed(user)
             |> delete(~p"/api/v1/account", %{confirm: "DELETE", apple_authorization_code: "code1", apple_client_id: "com.udonowapp.app"})
             |> json_response(200)

      assert_received {:apple, "/auth/token", %{"code" => "code1", "client_id" => "com.udonowapp.app", "client_secret" => secret}}
      assert_received {:apple, "/auth/revoke", %{"token" => "apple-rt", "token_type_hint" => "refresh_token"}}

      # The client secret is a valid ES256 JWT for our key.
      [h, c, sig] = String.split(secret, ".")
      assert %{"alg" => "ES256", "kid" => "KEY"} = h |> Base.url_decode64!(padding: false) |> Jason.decode!()
      assert %{"iss" => "TEAM", "sub" => "com.udonowapp.app"} = c |> Base.url_decode64!(padding: false) |> Jason.decode!()
      <<r::unsigned-big-size(256), s::unsigned-big-size(256)>> = Base.url_decode64!(sig, padding: false)
      der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})
      {:ECPrivateKey, _, _, params, pub, _} = key
      assert :public_key.verify("#{h}.#{c}", :sha256, der, {{:ECPoint, pub}, params})
    end

    test "needs the DELETE confirmation", %{conn: conn} do
      user = user!()
      assert conn |> authed(user) |> delete(~p"/api/v1/account", %{}) |> json_response(422)
      assert Udo.Repo.get(Udo.Accounts.User, user.id)
    end
  end
end
