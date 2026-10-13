defmodule Udo.MailerTest do
  # Not async: Udo.SiteVariables and the limits table are shared.
  use Udo.DataCase, async: false

  import Swoosh.TestAssertions

  alias Udo.{Mailer, SiteVariables}

  setup do
    SiteVariables.clear_cache()
    Mailer.reset_limits()
    {:ok, _} = SiteVariables.update(%{"notify_email" => "jay@example.com"})

    on_exit(fn ->
      SiteVariables.clear_cache()
      Mailer.reset_limits()
    end)
  end

  test "sends to the notify email, Reply-To the visitor" do
    assert :ok = Mailer.notify_admin("Hello", "Body", "sam@x.com")

    assert_email_sent(fn email ->
      assert email.to == [{"", "jay@example.com"}]
      assert email.reply_to == {"", "sam@x.com"}
      assert email.text_body == "Body"
    end)
  end

  test "line breaks are removed from the subject" do
    assert :ok = Mailer.notify_admin("Hi\r\nBcc: evil@x.com\nmore", "Body", "")

    assert_email_sent(fn email -> assert email.subject == "Hi Bcc: evil@x.com more" end)
  end

  test "a Reply-To that isn't one clean email is dropped" do
    for bad <- ["a@b.com\r\nBcc: x@y.com", "not-an-email", "a@b.com, c@d.com", "<a@b.com>", nil] do
      assert :ok = Mailer.notify_admin("Hi", "Body", bad)
      assert_email_sent(fn email -> assert email.reply_to == nil end)
    end
  end

  test "same IP: 3 per 10 minutes, then limited; other IPs still go" do
    for _ <- 1..3, do: assert(:ok = Mailer.notify_admin("Hi", "Body", "", "1.2.3.4"))
    assert {:error, :limited} = Mailer.notify_admin("Hi", "Body", "", "1.2.3.4")
    assert :ok = Mailer.notify_admin("Hi", "Body", "", "5.6.7.8")
  end

  test "100 per day for everyone, then limited" do
    day = div(System.system_time(:millisecond), 24 * 60 * 60_000)
    :ets.insert(:contact_email_limits, {{:day, day}, 100})

    assert {:error, :limited} = Mailer.notify_admin("Hi", "Body", "")
    assert_no_email_sent()
  end

  test "Test adapter: no sender Gmail or password needed" do
    refute Mailer.password_set?()
    assert :ok = Mailer.notify_admin("Hi", "Body", "")
  end

  test "no notify email and no sender: :error, nothing sent" do
    {:ok, _} = SiteVariables.update(%{"notify_email" => ""})
    assert :error = Mailer.notify_admin("Hi", "Body", "")
    assert_no_email_sent()
  end

  test "smtp_reason/1: short and safe for the log (never an address)" do
    auth = {:no_more_hosts, {:permanent_failure, "smtp.gmail.com", :auth_failed}}
    assert Mailer.smtp_reason(auth) == "permanent_failure auth_failed"

    reply =
      {:retries_exceeded,
       {:permanent_failure, "smtp.gmail.com", "550 5.1.1 <jay@example.com> does not exist"}}

    assert Mailer.smtp_reason(reply) == "permanent_failure code 550"
    refute Mailer.smtp_reason(reply) =~ "@"
    assert Mailer.smtp_reason(:timeout) == "timeout"
    assert Mailer.smtp_reason({"weird", "jay@example.com"}) == "unknown"
  end

  describe "SMTP adapter (prod)" do
    setup do
      old = Application.get_env(:udo, Mailer)
      on_exit(fn -> Application.put_env(:udo, Mailer, old) end)
      Application.put_env(:udo, Mailer, adapter: Swoosh.Adapters.SMTP, relay: "localhost")
    end

    test "no sender Gmail: :error" do
      Application.put_env(:udo, Mailer,
        adapter: Swoosh.Adapters.SMTP,
        relay: "localhost",
        password: "secret"
      )

      assert :error = Mailer.notify_admin("Hi", "Body", "")
    end

    test "no password: :error" do
      {:ok, _} = SiteVariables.update(%{"sender_email" => "sender@gmail.com"})
      refute Mailer.password_set?()
      assert :error = Mailer.notify_admin("Hi", "Body", "")
    end
  end
end
