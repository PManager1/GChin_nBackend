defmodule Udo.ReferralsTest do
  use Udo.DataCase, async: true

  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Accounts.User
  alias Udo.Referrals
  alias Udo.Referrals.Referral
  alias Udo.Repo

  describe "generate_code/0" do
    test "1,000 codes: 7 safe characters, no duplicates, none banned" do
      codes = for _ <- 1..1000, do: Referrals.generate_code()

      assert length(Enum.uniq(codes)) == 1000

      for code <- codes do
        assert code =~ ~r/^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{7}$/
        refute Referrals.blocked?(code, strict: true)
      end
    end

    test "never returns a code someone already has" do
      user = user!()
      refute Referrals.generate_code() == user.referral_code
      assert Referrals.taken?(user.referral_code)
      assert Referrals.taken?(String.downcase(user.referral_code))
    end
  end

  describe "blocked?/2" do
    test "reserved words, with or without hyphens" do
      assert Referrals.blocked?("ADMIN")
      assert Referrals.blocked?("bigshift")
      assert Referrals.blocked?("BIG-SHIFT")
      assert Referrals.blocked?("DOORDASH")
    end

    test "strong profanity anywhere, even split by hyphens" do
      assert Referrals.blocked?("XFUCKX")
      assert Referrals.blocked?("FU-CK")
    end

    test "short words only as a whole part, unless strict" do
      assert Referrals.blocked?("ASS")
      assert Referrals.blocked?("JOES-ASS")
      refute Referrals.blocked?("BASS-PRO")
      refute Referrals.blocked?("ESSEX-DELI")
      refute Referrals.blocked?("PEACOCK-CAFE")
      assert Referrals.blocked?("K7ASSQ2", strict: true)
    end

    test "normal codes pass" do
      refute Referrals.blocked?("JOES-PIZZA")
      refute Referrals.blocked?("K7M2QXA")
    end
  end

  describe "validate_code/1" do
    test "cleans up and accepts good codes" do
      assert Referrals.validate_code(" joes-pizza ") == {:ok, "JOES-PIZZA"}
      assert Referrals.validate_code("K7M") == {:ok, "K7M"}
    end

    test "each rule" do
      assert Referrals.validate_code("AB") == {:error, :too_short}
      assert Referrals.validate_code(String.duplicate("A", 31)) == {:error, :too_long}
      assert Referrals.validate_code("-JOE") == {:error, :bad_format}
      assert Referrals.validate_code("JOE-") == {:error, :bad_format}
      assert Referrals.validate_code("JO--E") == {:error, :bad_format}
      assert Referrals.validate_code("JOE PIZZA") == {:error, :bad_format}
      assert Referrals.validate_code("admin") == {:error, :reserved}
      assert Referrals.validate_code("udo-now") == {:error, :reserved}
      assert Referrals.validate_code("xfuckx") == {:error, :not_allowed}
    end
  end

  describe "change_code/3" do
    test "the old code becomes previous_code; a second change within 30 days is refused" do
      user = user!()
      old = user.referral_code

      assert {:ok, user} = Referrals.change_code(user, "joes-pizza")
      assert user.referral_code == "JOES-PIZZA"
      assert user.previous_code == old
      assert Referrals.taken?(old)

      assert Referrals.change_code(user, "joes-pizza-2") == {:error, :too_soon}
      assert {:ok, _} = Referrals.change_code(user, "joes-pizza-2", admin: true)
    end

    test "can't take someone's active or previous code" do
      a = user!()
      b = user!()
      {:ok, _} = Referrals.change_code(a, "AAA-CODE")

      assert Referrals.change_code(b, "aaa-code") == {:error, :taken}
      assert Referrals.change_code(b, a.referral_code) == {:error, :taken}
    end
  end

  describe "users get a code" do
    test "every new user gets one on insert" do
      user = Repo.insert!(%User{id: Ecto.UUID.generate(), phone: "+15550001111"})
      assert user.referral_code =~ ~r/^[A-Z2-9]{7}$/
      assert Repo.get!(User, user.id).referral_code == user.referral_code
    end

    test "signup through Udo.Auth gets a code" do
      user = Udo.Auth.find_or_create_user(:phone, "+15550002222", Ecto.UUID.generate())
      assert is_binary(user.referral_code)
    end

    test "ensure_code/1 gives a code to a user who has none, and keeps an existing one" do
      user = user!()
      Repo.update_all(from(u in User, where: u.id == ^user.id), set: [referral_code: nil])

      fixed = Referrals.ensure_code(%{user | referral_code: nil})
      assert is_binary(fixed.referral_code)
      assert Referrals.ensure_code(fixed).referral_code == fixed.referral_code
    end
  end

  describe "referrals table" do
    setup do
      %{referrer: user!(), referred: user!()}
    end

    defp referral_attrs(referrer, referred) do
      %{
        referrer_id: referrer.id,
        referred_id: referred.id,
        code_used: String.downcase(referrer.referral_code),
        referrer_role: :restaurant,
        referred_role: :customer,
        source: :link
      }
    end

    test "saves a pending referral with an uppercase code", %{referrer: referrer, referred: referred} do
      {:ok, referral} =
        %Referral{} |> Referral.create_changeset(referral_attrs(referrer, referred)) |> Repo.insert()

      referral = Repo.reload!(referral)
      assert referral.status == :pending
      assert referral.code_used == referrer.referral_code
      assert referral.referred_at
    end

    test "a person can only be referred once", %{referrer: referrer, referred: referred} do
      attrs = referral_attrs(referrer, referred)
      {:ok, _} = %Referral{} |> Referral.create_changeset(attrs) |> Repo.insert()

      other = user!()

      {:error, changeset} =
        %Referral{} |> Referral.create_changeset(%{attrs | referrer_id: other.id}) |> Repo.insert()

      assert {_, [constraint: :unique, constraint_name: "referrals_referred_id_uniq"]} =
               changeset.errors[:referred_id]
    end

    test "nobody can refer themselves", %{referrer: referrer} do
      {:error, changeset} =
        %Referral{} |> Referral.create_changeset(referral_attrs(referrer, referrer)) |> Repo.insert()

      assert {"can't refer yourself", _} = changeset.errors[:referred_id]
    end
  end

  # ---------------------------------------------------------------------------
  # Code lookup + driver cards (/d/CODE → /drive → linked when they become a driver)
  # ---------------------------------------------------------------------------

  # A user with a real 10-digit US number, as Supabase saves it (E.164).
  defp phone_user! do
    digits = "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))
    {Repo.insert!(%User{id: Ecto.UUID.generate(), phone: "+1" <> digits}), digits}
  end

  defp driver_lead!(digits, code, data \\ %{}) do
    Repo.insert!(%Udo.Lead{
      source: "driver_ref",
      kind: "driver",
      name: "Sam",
      phone: digits,
      data: Map.merge(%{"ref_code" => code, "consent" => true}, data)
    })
  end

  defp seat_lead!(code, data \\ %{}) do
    Repo.insert!(%Udo.Lead{
      source: "seat_claim",
      kind: "restaurant",
      name: "Ben",
      phone: "2025550100",
      data: Map.merge(%{"restaurant" => "Ben's Pho House", "ref_code" => code}, data)
    })
  end

  defp age!(lead, days) do
    at = DateTime.add(DateTime.utc_now(), -days, :day)
    Repo.update_all(from(l in Udo.Lead, where: l.id == ^lead.id), set: [inserted_at: at])
  end

  defp referral_for(driver), do: Repo.get_by(Referral, referred_id: driver.id)

  describe "resolve_code/1" do
    test "a user's current code, any case and spacing" do
      owner = user!()
      assert %{user: %User{id: id}} = Referrals.resolve_code(owner.referral_code)
      assert id == owner.id
      assert %{user: %User{id: ^id}} = Referrals.resolve_code("  " <> String.downcase(owner.referral_code) <> " ")
    end

    test "a user's previous code" do
      owner = user!()
      old = Referrals.generate_code()
      Repo.update_all(from(u in User, where: u.id == ^owner.id), set: [previous_code: old])
      assert %{user: %User{id: id}} = Referrals.resolve_code(old)
      assert id == owner.id
    end

    test "a seat claim's code: the restaurant once confirmed, and its owner once linked" do
      code = Referrals.generate_code()
      seat_lead!(code, %{"confirmed_at" => "2026-10-14T12:00:00Z"})
      assert Referrals.resolve_code(String.downcase(code)) == %{user: nil, restaurant: "Ben's Pho House"}
      assert Referrals.restaurant_for_code(code) == "Ben's Pho House"

      owner = user!()
      linked = Referrals.generate_code()
      seat_lead!(linked, %{"user_id" => owner.id, "confirmed_at" => "2026-10-14T12:00:00Z"})
      assert %{user: %User{id: id}, restaurant: "Ben's Pho House"} = Referrals.resolve_code(linked)
      assert id == owner.id
      # The owner's own code gives the confirmed name too.
      assert Referrals.restaurant_for_code(owner.referral_code) == "Ben's Pho House"
    end

    test "an unconfirmed seat's name is never shown: anyone can type any name on /owner" do
      code = Referrals.generate_code()
      seat_lead!(code)
      assert Referrals.resolve_code(code) == %{user: nil, restaurant: nil}
      assert Referrals.restaurant_for_code(code) == nil

      owner = user!()
      linked = Referrals.generate_code()
      seat_lead!(linked, %{"user_id" => owner.id})
      assert %{user: %User{}, restaurant: nil} = Referrals.resolve_code(linked)
      assert Referrals.restaurant_for_code(owner.referral_code) == nil
    end

    test "a linked seat's code still finds the owner when they kept their own code" do
      owner = user!()
      code = Referrals.generate_code()
      seat_lead!(code, %{"user_id" => owner.id, "confirmed_at" => "2026-10-14T12:00:00Z"})
      refute owner.referral_code == code
      assert %{user: %User{id: id}} = Referrals.resolve_code(code)
      assert id == owner.id
    end

    test "unknown or empty codes" do
      assert Referrals.resolve_code("NOPE-NOT-A-CODE") == nil
      assert Referrals.resolve_code("  ") == nil
      assert Referrals.resolve_code(nil) == nil
    end
  end

  describe "codes are unique across users and seat claims" do
    test "users → seat claims: a new seat code (generate_code) skips every user's code, old ones too" do
      user = user!()
      old = Referrals.generate_code()
      Repo.update_all(from(u in User, where: u.id == ^user.id), set: [previous_code: old])

      # claim_seat/1 takes its code from generate_code/0, which skips anything taken?/1.
      assert Referrals.taken?(user.referral_code)
      assert Referrals.taken?(old)
    end

    test "seat claims → users: nobody else can pick a seat's invite code" do
      code = "BENS-PHO"
      seat_lead!(code)
      user = user!()
      admin = user!()

      assert Referrals.change_code(user, "bens-pho") == {:error, :taken}
      assert Referrals.change_code(user, code, admin: true) == {:error, :taken}
      assert Referrals.admin_change_code(user.id, code, admin, "asked by phone") == {:error, :taken}
    end

    test "the seat's own owner can take it" do
      owner = user!()
      seat_lead!("BENS-PHO", %{"user_id" => owner.id})
      assert {:ok, %User{referral_code: "BENS-PHO"}} = Referrals.change_code(owner, "BENS-PHO")
    end
  end

  describe "adopt_code/2" do
    test "the owner takes the seat's code; their random code still works" do
      owner = user!()
      random = owner.referral_code
      code = Referrals.generate_code()
      seat_lead!(code, %{"user_id" => owner.id})

      assert {:ok, %User{referral_code: ^code, previous_code: ^random}} = Referrals.adopt_code(owner, String.downcase(code))
      # Safe to run again.
      assert {:ok, %User{referral_code: ^code}} = Referrals.adopt_code(owner, code)
    end

    test "keeps a code the owner or an admin already changed" do
      owner = user!()
      {:ok, owner} = Referrals.change_code(owner, "BENS-OWN")
      assert Referrals.adopt_code(owner, Referrals.generate_code()) == {:error, :custom_code}
      assert Repo.reload!(owner).referral_code == "BENS-OWN"
    end

    test "keeps a code that already has referrals" do
      owner = user!()
      friend = user!()
      Repo.insert!(%Referral{} |> Referral.create_changeset(referral_attrs(owner, friend)))
      assert Referrals.adopt_code(owner, Referrals.generate_code()) == {:error, :has_referrals}
    end

    test "never takes another seat's code" do
      owner = user!()
      other = user!()
      code = Referrals.generate_code()
      seat_lead!(code, %{"user_id" => other.id})
      assert Referrals.adopt_code(owner, code) == {:error, :taken}
    end
  end

  describe "attach_driver_ref/1" do
    test "links the driver to the code's owner, once" do
      owner = user!()
      {driver, digits} = phone_user!()
      lead = driver_lead!(digits, String.downcase(owner.referral_code))

      assert Referrals.attach_driver_ref(driver.id) == {:ok, :linked}
      referral = referral_for(driver)
      assert referral.referrer_id == owner.id
      assert {referral.source, referral.referrer_role, referral.referred_role} == {:qr, :restaurant, :driver}
      assert referral.code_used == owner.referral_code
      assert %{"linked" => true, "user_id" => user_id} = Repo.reload!(lead).data
      assert user_id == driver.id

      # Safe to run again: the lead is used up, nothing changes.
      assert Referrals.attach_driver_ref(driver.id) == :skip
      assert Repo.aggregate(from(r in Referral, where: r.referred_id == ^driver.id), :count) == 1
    end

    test "the newest scan wins" do
      first = user!()
      second = user!()
      {driver, digits} = phone_user!()
      driver_lead!(digits, first.referral_code) |> age!(3)
      driver_lead!(digits, second.referral_code)

      assert Referrals.attach_driver_ref(driver.id) == {:ok, :linked}
      assert referral_for(driver).referrer_id == second.id
    end

    test "a restaurant not confirmed yet: stamped pending_owner, no row" do
      code = Referrals.generate_code()
      seat_lead!(code)
      {driver, digits} = phone_user!()
      lead = driver_lead!(digits, code)

      assert Referrals.attach_driver_ref(driver.id) == {:ok, "pending_owner"}
      refute referral_for(driver)
      assert %{"linked" => false, "unlinked_reason" => "pending_owner"} = Repo.reload!(lead).data
    end

    test "already referred: the old referral is kept" do
      owner = user!()
      friend = user!()
      {driver, digits} = phone_user!()
      Repo.insert!(%Referral{} |> Referral.create_changeset(referral_attrs(friend, driver)))
      lead = driver_lead!(digits, owner.referral_code)

      assert Referrals.attach_driver_ref(driver.id) == {:ok, "already_referred"}
      assert referral_for(driver).referrer_id == friend.id
      assert %{"unlinked_reason" => "already_referred"} = Repo.reload!(lead).data
    end

    test "an owner who scans their own card is not their own referral" do
      {owner, digits} = phone_user!()
      lead = driver_lead!(digits, owner.referral_code)

      assert Referrals.attach_driver_ref(owner.id) == {:ok, "self_referral"}
      refute referral_for(owner)
      assert %{"unlinked_reason" => "self_referral"} = Repo.reload!(lead).data
    end

    test "no lead, or one older than 60 days: nothing" do
      owner = user!()
      {driver, digits} = phone_user!()
      assert Referrals.attach_driver_ref(driver.id) == :skip

      driver_lead!(digits, owner.referral_code) |> age!(61)
      assert Referrals.attach_driver_ref(driver.id) == :skip
      refute referral_for(driver)
    end

    test "attach_driver_ref_daily/1 looks once a day" do
      owner = user!()
      {driver, digits} = phone_user!()
      assert Referrals.attach_driver_ref_daily(driver.id) == :skip

      # A lead saved after the first try waits for the next day (or the admin role change).
      driver_lead!(digits, owner.referral_code)
      assert Referrals.attach_driver_ref_daily(driver.id) == :skip
      refute referral_for(driver)
      assert Referrals.attach_driver_ref(driver.id) == {:ok, :linked}
    end
  end

  describe "credit_pending_drivers/1" do
    test "driver goes online first, restaurant is confirmed second: the referral row exists" do
      code = Referrals.generate_code()
      seat = seat_lead!(code)
      {driver, digits} = phone_user!()
      lead = driver_lead!(digits, code)
      assert Referrals.attach_driver_ref(driver.id) == {:ok, "pending_owner"}

      # Jay confirms the seat and it's linked to the owner's account.
      owner = user!()
      seat |> Ecto.Changeset.change(data: Map.put(seat.data, "user_id", owner.id)) |> Repo.update!()

      assert Referrals.credit_pending_drivers(owner) == 1
      assert referral_for(driver).referrer_id == owner.id
      data = Repo.reload!(lead).data
      assert data["linked"] == true
      refute Map.has_key?(data, "unlinked_reason")

      # Safe to run again.
      assert Referrals.credit_pending_drivers(owner) == 0
      assert Repo.aggregate(from(r in Referral, where: r.referred_id == ^driver.id), :count) == 1
    end

    test "only pending_owner leads are checked again" do
      owner = user!()
      friend = user!()
      {driver, digits} = phone_user!()
      Repo.insert!(%Referral{} |> Referral.create_changeset(referral_attrs(friend, driver)))
      lead = driver_lead!(digits, owner.referral_code, %{"user_id" => driver.id, "linked" => false, "unlinked_reason" => "already_referred"})

      assert Referrals.credit_pending_drivers(owner) == 0
      assert Repo.reload!(lead).data["unlinked_reason"] == "already_referred"
    end

    test "a pending driver who turns out to be the owner is not credited" do
      code = Referrals.generate_code()
      seat = seat_lead!(code)
      {owner, digits} = phone_user!()
      lead = driver_lead!(digits, code)
      assert Referrals.attach_driver_ref(owner.id) == {:ok, "pending_owner"}

      seat |> Ecto.Changeset.change(data: Map.put(seat.data, "user_id", owner.id)) |> Repo.update!()
      assert Referrals.credit_pending_drivers(owner) == 0
      refute referral_for(owner)
      assert Repo.reload!(lead).data["unlinked_reason"] == "self_referral"
    end
  end

  describe "when linking happens" do
    test "an admin making someone a driver links them; another role doesn't" do
      owner = user!()
      {driver, digits} = phone_user!()
      Repo.insert!(%Udo.Admin.AdminProfile{id: driver.id, roles: ["user"]})
      driver_lead!(digits, owner.referral_code)

      {:ok, _} = Udo.Admin.AdminUsers.update_roles(driver.id, ["customer"])
      refute referral_for(driver)

      {:ok, _} = Udo.Admin.AdminUsers.update_roles(driver.id, ["driver"])
      assert referral_for(driver).referrer_id == owner.id
    end

    test "never at signup: a customer who scanned a card isn't linked" do
      owner = user!()
      digits = "303" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))
      lead = driver_lead!(digits, owner.referral_code)

      user = Udo.Auth.find_or_create_user(:phone, "+1" <> digits, Ecto.UUID.generate())
      refute referral_for(user)
      refute Map.has_key?(Repo.reload!(lead).data, "user_id")
    end
  end
end
