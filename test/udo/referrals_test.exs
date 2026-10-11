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
end
