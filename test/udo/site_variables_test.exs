defmodule Udo.SiteVariablesTest do
  # Not async: the in-memory copy is shared by every test.
  use Udo.DataCase, async: false

  alias Udo.{Metadata, Repo, SiteVariables}

  setup do
    SiteVariables.clear_cache()
    on_exit(&SiteVariables.clear_cache/0)
  end

  test "defaults before anything is saved" do
    assert SiteVariables.company_name() == "BigShift"
    assert SiteVariables.contact() == %{"contact_phone" => nil, "contact_email" => nil}
  end

  test "update saves the row and refreshes the in-memory copy" do
    assert {:ok, values} =
             SiteVariables.update(%{
               "company_name" => "  Acme  ",
               "contact_phone" => "(555) 123-4567",
               "contact_email" => "Help@Acme.com"
             })

    assert values["company_name"] == "Acme"
    assert SiteVariables.company_name() == "Acme"

    assert SiteVariables.contact() == %{
             "contact_phone" => "(555) 123-4567",
             "contact_email" => "help@acme.com"
           }

    assert Repo.get!(Metadata, "site_variables").data["company_name"] == "Acme"
  end

  test "keys not given keep their value; blank phone/email clears it" do
    {:ok, _} = SiteVariables.update(%{"company_name" => "Acme", "contact_email" => "a@b.co"})
    {:ok, _} = SiteVariables.update(%{"contact_email" => ""})

    assert SiteVariables.company_name() == "Acme"
    assert SiteVariables.contact()["contact_email"] == nil
  end

  test "bad values are rejected and nothing is saved" do
    assert {:error, errors} =
             SiteVariables.update(%{
               "company_name" => "",
               "contact_phone" => "123",
               "contact_email" => "nope"
             })

    assert errors == %{
             "company_name" => "enter a name",
             "contact_phone" => "enter a valid phone number",
             "contact_email" => "enter a valid email"
           }

    assert Repo.get(Metadata, "site_variables") == nil
    assert SiteVariables.company_name() == "BigShift"
  end

  test "company name is at most 60 characters" do
    assert {:error, %{"company_name" => "max 60 characters"}} =
             SiteVariables.update(%{"company_name" => String.duplicate("a", 61)})
  end

  test "admin phone: a phone, never an email, never in contact()" do
    assert {:ok, _} = SiteVariables.update(%{"admin_phone" => "(555) 000-1111"})
    # Saved with dashes; a leading 1 is dropped.
    assert SiteVariables.admin_phone() == "555-000-1111"
    assert {:ok, _} = SiteVariables.update(%{"admin_phone" => "+1 555 000 2222"})
    assert SiteVariables.admin_phone() == "555-000-2222"
    refute Map.has_key?(SiteVariables.contact(), "admin_phone")

    assert {:error, %{"admin_phone" => "enter a valid phone number"}} =
             SiteVariables.update(%{"admin_phone" => "jay@example.com"})
  end

  test "notify and sender emails: valid emails, private (never in contact())" do
    assert {:ok, _} =
             SiteVariables.update(%{
               "notify_email" => " Jay@Example.com ",
               "sender_email" => "sender@gmail.com"
             })

    assert SiteVariables.notify_email() == "jay@example.com"
    assert SiteVariables.sender_email() == "sender@gmail.com"
    refute Map.has_key?(SiteVariables.contact(), "notify_email")
    refute Map.has_key?(SiteVariables.contact(), "sender_email")

    assert {:error,
            %{"notify_email" => "enter a valid email", "sender_email" => "enter a valid email"}} =
             SiteVariables.update(%{"notify_email" => "nope", "sender_email" => "(555) 000-1111"})

    assert {:ok, _} = SiteVariables.update(%{"notify_email" => ""})
    assert SiteVariables.notify_email() == nil
  end

  test "call-back hours: start-end, or blank for always" do
    assert {:ok, _} = SiteVariables.update(%{"callback_hours" => " 9 - 21 "})
    assert SiteVariables.callback_hours() == "9-21"

    assert {:error, %{"callback_hours" => _}} =
             SiteVariables.update(%{"callback_hours" => "21-9"})

    assert {:error, %{"callback_hours" => _}} = SiteVariables.update(%{"callback_hours" => "abc"})

    assert {:error, %{"callback_hours" => _}} =
             SiteVariables.update(%{"callback_hours" => "9-25"})

    assert {:ok, _} = SiteVariables.update(%{"callback_hours" => ""})
    assert SiteVariables.callback_hours() == nil
  end

  test "Talk to Jay pages: /contact by default, a picked list, or none" do
    assert SiteVariables.talk_to_jay_pages() == ["/contact"]

    assert {:ok, _} =
             SiteVariables.update(%{
               "talk_to_jay_pages" => ["", "/owner", "/store/:id", "/owner"]
             })

    assert SiteVariables.talk_to_jay_pages() == ["/owner", "/store/:id"]

    assert {:ok, _} = SiteVariables.update(%{"talk_to_jay_pages" => [""]})
    assert SiteVariables.talk_to_jay_pages() == []

    assert {:error, %{"talk_to_jay_pages" => _}} =
             SiteVariables.update(%{"talk_to_jay_pages" => "oops"})
  end

  test "content: name => value rows, whole list replaced, bad names rejected" do
    assert SiteVariables.content() == %{}

    assert {:ok, _} =
             SiteVariables.update(%{
               "content" => %{
                 "none" => "",
                 "0" => %{"name" => " home_tagline ", "value" => " Fast groceries "},
                 "1" => %{"name" => "", "value" => ""},
                 "2" => %{"name" => "footer-note", "value" => "Hi"}
               }
             })

    assert SiteVariables.content() == %{"home_tagline" => "Fast groceries", "footer-note" => "Hi"}
    assert SiteVariables.content("home_tagline") == "Fast groceries"
    assert SiteVariables.content("missing") == nil

    # Removing a row removes it; other settings keep their value.
    assert {:ok, _} =
             SiteVariables.update(%{
               "content" => %{"0" => %{"name" => "footer-note", "value" => "Bye"}}
             })

    assert SiteVariables.content() == %{"footer-note" => "Bye"}
    assert SiteVariables.company_name() == "BigShift"

    for {rows, reason} <- [
          {%{"0" => %{"name" => "", "value" => "x"}}, "every value needs a name"},
          {%{"0" => %{"name" => "has space", "value" => "x"}}, "names: letters"},
          {%{"0" => %{"name" => "a", "value" => "1"}, "1" => %{"name" => "a", "value" => "2"}},
           "only once"}
        ] do
      assert {:error, %{"content" => error}} = SiteVariables.update(%{"content" => rows})
      assert error =~ reason
    end

    assert SiteVariables.content() == %{"footer-note" => "Bye"}
  end

  describe "site_domain (Website Address)" do
    test "not set: falls back to the server's own host and URL" do
      assert SiteVariables.site_domain() == UdoWeb.Endpoint.host()
      assert SiteVariables.site_url() == UdoWeb.Endpoint.url()
      # nil, a missing key and "" all mean "not set".
      for values <- [%{"site_domain" => nil}, %{}, %{"site_domain" => ""}] do
        assert SiteVariables.site_domain(values) == UdoWeb.Endpoint.host()
        assert SiteVariables.site_url(values) == UdoWeb.Endpoint.url()
      end
    end

    test "a pasted URL is cleaned down to the domain" do
      assert {:ok, _} =
               SiteVariables.update(%{"site_domain" => "  https://BigShiftCo.com/menu?x=1#a "})

      assert SiteVariables.site_domain() == "bigshiftco.com"
      assert SiteVariables.site_url() == "https://bigshiftco.com"

      assert {:ok, _} = SiteVariables.update(%{"site_domain" => "www.bigshiftco.com/"})
      assert SiteVariables.site_domain() == "www.bigshiftco.com"
    end

    test "bad addresses are rejected and nothing is saved" do
      for bad <- ["bad domain", "-x.com", "nodot", "https://", "x..com"] do
        assert {:error, %{"site_domain" => "enter a website address like bigshiftco.com"}} =
                 SiteVariables.update(%{"site_domain" => bad})
      end

      assert Repo.get(Metadata, "site_variables") == nil
    end

    test "blank clears it back to the server's host" do
      {:ok, _} = SiteVariables.update(%{"site_domain" => "bigshiftco.com"})
      {:ok, _} = SiteVariables.update(%{"site_domain" => ""})
      assert SiteVariables.site_domain() == UdoWeb.Endpoint.host()
    end

    test "saving one field leaves the other alone" do
      {:ok, _} = SiteVariables.update(%{"company_name" => "Acme"})
      {:ok, _} = SiteVariables.update(%{"site_domain" => "bigshiftco.com"})
      assert SiteVariables.company_name() == "Acme"

      {:ok, _} = SiteVariables.update(%{"company_name" => "BigShift"})
      assert SiteVariables.site_domain() == "bigshiftco.com"
    end

    test "referral links use it" do
      assert Udo.Referrals.link("ABC2345") == UdoWeb.Endpoint.url() <> "/r/ABC2345"
      {:ok, _} = SiteVariables.update(%{"site_domain" => "bigshiftco.com"})
      assert Udo.Referrals.link("ABC2345") == "https://bigshiftco.com/r/ABC2345"
    end
  end
end
