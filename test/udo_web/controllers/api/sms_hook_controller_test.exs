defmodule UdoWeb.Api.SmsHookControllerTest do
  use UdoWeb.ConnCase

  @path "/api/v1/auth/sms-hook"

  # Signed the way Supabase does it: HMAC-SHA256 with the base64 key after "v1,whsec_".
  defp sign(content) do
    "v1,whsec_" <> b64 = Application.get_env(:udo, :sms)[:hook_secret]
    :crypto.mac(:hmac, :sha256, Base.decode64!(b64), content) |> Base.encode64()
  end

  defp payload(phone \\ "+15551234567", otp \\ "571350") do
    Jason.encode!(%{"user" => %{"phone" => phone}, "sms" => %{"otp" => otp}})
  end

  defp post_hook(body, opts \\ []) do
    id = "msg_1"
    t = Keyword.get(opts, :t, System.os_time(:second))
    sig = Keyword.get(opts, :sig, sign("#{id}.#{t}.#{body}"))

    Phoenix.ConnTest.build_conn()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("webhook-id", id)
    |> put_req_header("webhook-timestamp", to_string(t))
    |> put_req_header("webhook-signature", "v1,#{sig}")
    |> Phoenix.ConnTest.dispatch(UdoWeb.Endpoint, :post, @path, body)
  end

  # The stub runs in the test process, so self() is the test.
  defp stub_sns(status \\ 200) do
    test = self()

    Req.Test.stub(Udo.Auth.SnsClient, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:sns, URI.decode_query(body), Plug.Conn.get_req_header(conn, "authorization")})
      conn |> Plug.Conn.put_status(status) |> Req.Test.text("<PublishResponse/>")
    end)
  end

  test "a signed hook sends the code by SMS, branded BigShift" do
    stub_sns()

    conn = post_hook(payload())
    assert json_response(conn, 200) == %{}

    assert_received {:sns, form, [auth]}
    assert form["Action"] == "Publish"
    assert form["PhoneNumber"] == "+15551234567"
    assert form["Message"] =~ ~r/^BigShift: Your verification code is 571350\./
    assert form["MessageAttributes.entry.1.Value.StringValue"] == "Transactional"
    assert form["MessageAttributes.entry.2.Value.StringValue"] == "+12704861230"
    assert auth =~ "AWS4-HMAC-SHA256"
  end

  test "a bad, stale or missing signature is refused and nothing is sent" do
    stub_sns()

    assert post_hook(payload(), sig: "nope").status == 401
    assert post_hook(payload(), t: System.os_time(:second) - 600).status == 401

    unsigned =
      Phoenix.ConnTest.build_conn()
      |> put_req_header("content-type", "application/json")
      |> Phoenix.ConnTest.dispatch(UdoWeb.Endpoint, :post, @path, payload())

    assert json_response(unsigned, 401)["error"]["http_code"] == 401
    refute_received {:sns, _, _}
  end

  test "a payload without phone or code is a 400" do
    stub_sns()

    assert post_hook(payload("", "123456")).status == 400
    assert post_hook(payload("+15551234567", "")).status == 400
    refute_received {:sns, _, _}
  end

  test "an SNS failure is a 500 so Supabase reports it" do
    stub_sns(403)
    assert json_response(post_hook(payload()), 500)["error"]["message"] == "Failed to send SMS"
  end
end
