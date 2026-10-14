defmodule UdoWeb.AuthModalsTest do
  use UdoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  # data-phone = the shared dash formatter in app.js (202-555-0147).
  test "sign-in phone box gets the dash formatter" do
    html = render_component(UdoWeb.SigninModal, id: "signin", open: true)

    assert html =~ ~r/<input[^>]*type="tel"[^>]*id="phone-input"[^>]*data-phone/s
  end

  test "sign-in code boxes never get the dash formatter" do
    html = render_component(UdoWeb.SigninModal, id: "signin", open: true, auth_stage: :otp)

    assert html =~ "data-otp-box"
    refute html =~ "data-phone"
  end

  test "sign-up phone box gets the dash formatter" do
    html = render_component(UdoWeb.SignupModal, id: "signup", open: true)

    assert html =~ ~r/<input[^>]*id="signupPhone"[^>]*data-phone/s
  end
end
