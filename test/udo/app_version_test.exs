defmodule Udo.AppVersionTest do
  # Changes the global :app_config (store link fallbacks), so not async.
  use Udo.DataCase, async: false

  alias Udo.AppVersion

  setup do
    saved = Application.get_env(:udo, :app_config)
    on_exit(fn -> Application.put_env(:udo, :app_config, saved) end)

    Application.put_env(:udo, :app_config,
      ios_app_store_url: "https://apps.apple.com/app/id123",
      android_play_store_url: "https://play.google.com/store/apps/details?id=com.udo"
    )

    :ok
  end

  describe "settings" do
    test "defaults: 0.0.0, store links from config, default text" do
      s = AppVersion.get()

      for app <- ~w(ic ip ac ap), do: assert(s["#{app}_min_version"] == "0.0.0")
      assert s["ic_store_url"] == "https://apps.apple.com/app/id123"
      assert s["ap_store_url"] == "https://play.google.com/store/apps/details?id=com.udo"
      assert s["customer_update_title"] == "Update required"
      assert s["pro_update_message"] == AppVersion.default_message()
    end

    test "update saves and merges; a blank min keeps the old value" do
      assert {:ok, _} = AppVersion.update(%{"ic_min_version" => "1.2.0", "ac_min_version" => "1.0"})
      assert {:ok, s} = AppVersion.update(%{"ic_min_version" => " ", "ip_min_version" => "2.0"})

      assert s["ic_min_version"] == "1.2.0"
      assert s["ac_min_version"] == "1.0"
      assert s["ip_min_version"] == "2.0"
    end

    test "a blank store link or message goes back to the default" do
      {:ok, _} = AppVersion.update(%{"ic_store_url" => "https://apps.apple.com/app/id999", "pro_update_title" => "Hi"})
      {:ok, s} = AppVersion.update(%{"ic_store_url" => "", "pro_update_title" => ""})

      assert s["ic_store_url"] == "https://apps.apple.com/app/id123"
      assert s["pro_update_title"] == "Update required"
    end

    test "bad values are rejected and nothing is saved" do
      assert {:error, errors} =
               AppVersion.update(%{
                 "ic_min_version" => "1.2.beta",
                 "ac_store_url" => "http://x.com",
                 "customer_update_title" => String.duplicate("a", 61),
                 "pro_update_message" => String.duplicate("a", 301)
               })

      assert Map.keys(errors) |> Enum.sort() ==
               ~w(ac_store_url customer_update_title ic_min_version pro_update_message)

      assert AppVersion.get()["ic_min_version"] == "0.0.0"
    end

    test "unknown keys are ignored" do
      {:ok, s} = AppVersion.update(%{"hack" => "x", "ic_min_version" => "1.0"})
      refute Map.has_key?(s, "hack")
    end
  end

  describe "compare" do
    test "piece by piece as numbers, a missing piece counts as 0" do
      assert AppVersion.compare("1.0", "1.0.0") == :eq
      assert AppVersion.compare("1.10", "1.9") == :gt
      assert AppVersion.compare("0.0.1", "1.0") == :lt
      assert AppVersion.compare("2", "1.9.9") == :gt
    end

    test "0.0.0 blocks no one" do
      refute AppVersion.blocked?("0.0.0", "0.0.0")
      refute AppVersion.blocked?("0.0.1", "0.0.0")
      assert AppVersion.blocked?("1.0", "1.0.1")
    end
  end

  describe "versions people launch" do
    test "record_seen counts up per app and version, newest first" do
      AppVersion.record_seen("ic", "1.0.0")
      AppVersion.record_seen("ic", "1.0.0")
      AppVersion.record_seen("ic", "1.10")
      AppVersion.record_seen("ac", "1.0")

      assert [%{version: "1.10", count: 1}, %{version: "1.0.0", count: 2, last_seen: %DateTime{}}] =
               AppVersion.seen()["ic"]

      assert [%{version: "1.0", count: 1}] = AppVersion.seen()["ac"]
      assert AppVersion.seen()["ip"] == []
    end

    test "unknown apps and junk versions are ignored" do
      assert {:error, :invalid_app} = AppVersion.record_seen("xx", "1.0")
      assert {:error, :invalid_version} = AppVersion.record_seen("ic", "1.0; drop table")
      assert AppVersion.seen()["ic"] == []
    end

    test "opens_below and seen_at_least?" do
      for _ <- 1..3, do: AppVersion.record_seen("ap", "1.0")
      AppVersion.record_seen("ap", "1.2")

      assert AppVersion.opens_below("ap", "1.2") == 3
      assert AppVersion.opens_below("ap", "1.0") == 0
      assert AppVersion.seen_at_least?("ap", "1.2")
      refute AppVersion.seen_at_least?("ap", "2.0")
    end
  end
end
