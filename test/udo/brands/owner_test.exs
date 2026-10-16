defmodule Udo.Brands.OwnerTest do
  # Restaurant owners: setup on /merchant makes the brand, Jay approves it on /a/leads, Go live.
  use Udo.DataCase, async: true

  import Ecto.Query

  alias Udo.Accounts.User
  alias Udo.Admin.AdminProfile
  alias Udo.Brands
  alias Udo.Brands.{Brand, BrandLocation}
  alias Udo.{Lead, Leads, Referrals, Repo}
  alias Udo.Referrals.Referral

  defp digits, do: "202" <> (System.unique_integer([:positive]) |> rem(10_000_000) |> Integer.to_string() |> String.pad_leading(7, "0"))

  defp account!(digits \\ digits()), do: Repo.insert!(%User{id: Ecto.UUID.generate(), phone: "+1" <> digits})

  defp claim!(user, data \\ %{}, attrs \\ %{}) do
    Repo.insert!(
      struct(
        %Lead{
          source: "seat_claim",
          kind: "restaurant",
          name: "Maria de la Cruz",
          phone: Leads.phone_digits(user.phone),
          data: Map.merge(%{"restaurant" => "Ben's Pho House", "zip" => "20002", "page" => "/owner"}, data)
        },
        attrs
      )
    )
  end

  @setup %{"street" => "412 H St NE", "suite" => "Unit 2", "code" => "BENS-PHO", "terms" => "true"}

  # Each owner gets their own code, so a test can make several.
  defp owner_brand!(data \\ %{}) do
    user = account!()
    lead = claim!(user, data)
    {:ok, brand} = Brands.create_owner_brand(user, lead, %{@setup | "code" => "BENS-#{System.unique_integer([:positive])}"})
    {Repo.reload!(user), Repo.reload!(lead), brand}
  end

  defp roles(user_id), do: Repo.one(from p in AdminProfile, where: p.id == ^user_id, select: p.roles)

  defp existing_brand!(name, attrs \\ %{}) do
    %Brand{} |> Brand.changeset(Map.merge(%{id: Brand.new_id(), name: name, brand_type: "restaurant"}, attrs)) |> Repo.insert!()
  end

  defp location!(brand, attrs) do
    %BrandLocation{}
    |> BrandLocation.changeset(Map.merge(%{id: Brand.new_id(), brand_id: brand.id, name: brand.name, address: "1 Old St", zip_code: "20002"}, attrs))
    |> Repo.insert!()
  end

  describe "create_owner_brand/3" do
    test "makes a brand that's not live, its location, the code, and fills the profile" do
      {user, lead, brand} = owner_brand!(%{"ref" => "FRIEND"})

      assert %Brand{name: "Ben's Pho House", brand_type: "restaurant", is_active: false, accept_online_orders: false, owner_approved_at: nil} = brand
      assert brand.owner_user_id == user.id
      assert user.referral_code =~ ~r/^BENS-\d+$/

      location = Repo.get!(BrandLocation, lead.data["location_id"])
      assert {location.brand_id, location.address, location.zip_code, location.state, location.is_active} ==
               {brand.id, "412 H St NE, Unit 2", "20002", "DC", false}

      assert %{"brand_id" => brand_id, "street" => "412 H St NE", "suite" => "Unit 2", "terms_version" => "draft"} = lead.data
      assert brand_id == brand.id
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["setup_done_at"])
      assert {:ok, _, _} = DateTime.from_iso8601(lead.data["terms_agreed_at"])

      profile = Repo.get!(AdminProfile, user.id)
      assert {profile.first_name, profile.last_name} == {"Maria", "de la Cruz"}
      # Not approved yet: no role, no referral.
      refute "restaurant-owner" in (roles(user.id) || [])
      refute Repo.get_by(Referral, referred_id: user.id)
      assert Brands.owner_view(user).state == :waiting
    end

    test "never overwrites a profile name or the login email; the contact email fills an empty one" do
      user = Repo.insert!(%User{id: Ecto.UUID.generate(), phone: "+1" <> digits(), email: "login@me.com"})
      Repo.insert!(%AdminProfile{id: user.id, first_name: "Real", last_name: ""})
      lead = claim!(user, %{}, %{email: "maria@tacos.com"})

      assert {:ok, _} = Brands.create_owner_brand(user, lead, @setup)
      profile = Repo.get!(AdminProfile, user.id)
      assert {profile.first_name, profile.last_name, profile.email} == {"Real", "de la Cruz", "maria@tacos.com"}
      assert Repo.reload!(user).email == "login@me.com"
    end

    test "checks the phone, the street, the terms and the code; only once; one brand per owner" do
      user = account!()
      lead = claim!(user)
      other = account!()

      assert {:error, :invalid, "This claim is for a different phone number."} = Brands.create_owner_brand(other, lead, @setup)
      assert {:error, :invalid, "Add your street address."} = Brands.create_owner_brand(user, lead, %{@setup | "street" => " "})
      assert {:error, :invalid, "Accept the merchant terms to continue."} = Brands.create_owner_brand(user, lead, %{@setup | "terms" => "false"})
      assert {:error, :invalid, _} = Brands.create_owner_brand(user, lead, %{@setup | "code" => "-x-"})
      assert Repo.aggregate(from(b in Brand, where: b.owner_user_id == ^user.id), :count) == 0

      assert {:ok, _} = Brands.create_owner_brand(user, lead, @setup)
      assert {:error, :invalid, "This restaurant is already set up."} = Brands.create_owner_brand(user, lead, @setup)

      second = claim!(user)
      assert {:error, :invalid, "You already have a restaurant. Call Jay to add another."} =
               Brands.create_owner_brand(user, second, %{@setup | "code" => "BENS-TWO"})
    end

    test "a code someone else has is refused, and nothing is saved" do
      {:ok, _} = Referrals.change_code(account!(), "BENS-PHO", admin: true)
      user = account!()
      lead = claim!(user)

      assert {:error, :invalid, "That code is already taken."} = Brands.create_owner_brand(user, lead, @setup)
      refute Brands.owned_brand(user)
      refute Repo.reload!(lead).data["setup_done_at"]
    end
  end

  describe "approve_owner_brand/3" do
    test "as a new brand: approved, role given, city and state saved, code can change" do
      {user, _lead, brand} = owner_brand!()

      assert {:ok, approved} = Brands.approve_owner_brand(brand.id, nil, city: "Washington", state: "dc", code: "BENS-PHO-DC")
      assert approved.id == brand.id
      assert approved.owner_approved_at
      assert "restaurant-owner" in roles(user.id)
      assert Repo.reload!(user).referral_code == "BENS-PHO-DC"
      assert %{state: :approved, location: %{city: "Washington", state: "DC"}} = Brands.owner_view(user)

      assert {:error, :invalid, "This restaurant isn't waiting for approval."} = Brands.approve_owner_brand(brand.id, nil, [])
    end

    test "credits the claim's referral code only now, and notes an earlier referral" do
      friend = account!()
      {user, _lead, brand} = owner_brand!(%{"ref" => friend.referral_code})
      refute Repo.get_by(Referral, referred_id: user.id)

      {:ok, _} = Brands.approve_owner_brand(brand.id, nil, [])
      assert Repo.get_by(Referral, referred_id: user.id).referrer_id == friend.id

      # Already referred (say, as a customer): the earlier one wins, the lead says so.
      first = account!()
      {user2, lead2, brand2} = owner_brand!(%{"ref" => friend.referral_code})
      Repo.insert!(%Referral{} |> Referral.create_changeset(%{referrer_id: first.id, referred_id: user2.id, code_used: first.referral_code, referrer_role: :customer, referred_role: :customer, source: :link}))
      {:ok, _} = Brands.approve_owner_brand(brand2.id, nil, [])
      assert Repo.get_by(Referral, referred_id: user2.id).referrer_id == first.id
      assert Repo.reload!(lead2).data["referral_note"] == "already_referred"
    end

    test "attach to an existing brand with no location: the owner's location moves over, the pending brand goes" do
      {user, lead, pending} = owner_brand!()
      existing = existing_brand!("Ben's Pho")

      assert {:ok, brand} = Brands.approve_owner_brand(pending.id, nil, attach_to: existing.id)
      assert brand.id == existing.id
      assert brand.owner_user_id == user.id
      refute Repo.get(Brand, pending.id)

      location = Repo.get!(BrandLocation, lead.data["location_id"])
      assert location.brand_id == existing.id
      assert location.address == "412 H St NE, Unit 2"
      assert Repo.reload!(lead).data["brand_id"] == existing.id
    end

    test "attach when the brand has a location in that zip: keep it, or use the owner's address" do
      {_user, lead, pending} = owner_brand!()
      existing = existing_brand!("Ben's Pho")
      old = location!(existing, %{})

      assert {:ok, _} = Brands.approve_owner_brand(pending.id, nil, attach_to: existing.id, location: "keep")
      refute Repo.get(BrandLocation, lead.data["location_id"])
      assert Repo.reload!(old).address == "1 Old St"

      {_user, lead2, pending2} = owner_brand!()
      existing2 = existing_brand!("Pho Two")
      old2 = location!(existing2, %{})

      assert {:ok, _} = Brands.approve_owner_brand(pending2.id, nil, attach_to: existing2.id, location: "owner")
      refute Repo.get(BrandLocation, lead2.data["location_id"])
      assert Repo.reload!(old2).address == "412 H St NE, Unit 2"
    end

    test "a brand with another owner can't be attached to" do
      {_user, _lead, pending} = owner_brand!()
      taken = existing_brand!("Ben's Pho") |> Ecto.Changeset.change(owner_user_id: account!().id) |> Repo.update!()

      assert {:error, :invalid, "That brand already has another owner. Use Change owner on it first."} =
               Brands.approve_owner_brand(pending.id, nil, attach_to: taken.id)

      assert Repo.get(Brand, pending.id)
    end
  end

  describe "similar_brands/3" do
    test "finds brands by name, live or not, with or without a location; same zip first" do
      far = existing_brand!("Bens Pho Express", %{is_active: true})
      location!(far, %{zip_code: "10001"})
      near = existing_brand!("Ben's Pho")
      location!(near, %{zip_code: "20002"})
      bare = existing_brand!("BENS PHO HOUSE")
      _other = existing_brand!("Taco Stand")

      result = Brands.similar_brands("Ben's Pho House", "20002")
      ids = Enum.map(result, & &1.brand.id)
      assert hd(ids) == near.id
      assert far.id in ids
      assert bare.id in ids
      assert Enum.find(result, &(&1.brand.id == bare.id)).locations == 0
      assert length(ids) == 3
    end
  end

  describe "change_brand_owner/3" do
    test "the brand, the role and the printed code move to the new owner" do
      {manager, _lead, brand} = owner_brand!()
      code = manager.referral_code
      {:ok, _} = Brands.approve_owner_brand(brand.id, nil, [])
      real_digits = digits()
      real = account!(real_digits)
      real_old = real.referral_code

      assert {:ok, brand} = Brands.change_brand_owner(brand.id, real_digits, nil)
      assert brand.owner_user_id == real.id
      assert "restaurant-owner" in roles(real.id)
      refute "restaurant-owner" in roles(manager.id)

      real = Repo.reload!(real)
      assert {real.referral_code, real.previous_code} == {code, real_old}
      assert %{user: %User{id: id}} = Referrals.resolve_code(code)
      assert id == real.id
      refute Repo.reload!(manager).referral_code == code
    end

    test "refused without an account, for the same owner, or someone who has a restaurant" do
      {manager, _lead, brand} = owner_brand!()
      assert {:error, :invalid, "No account with that phone. They need to log in once first."} = Brands.change_brand_owner(brand.id, digits(), nil)
      assert {:error, :invalid, "That's already the owner."} = Brands.change_brand_owner(brand.id, manager.phone, nil)

      {busy, _lead, _brand} = owner_brand!()
      assert {:error, :invalid, "That person already owns a restaurant."} = Brands.change_brand_owner(brand.id, busy.phone, nil)
    end
  end

  describe "go_live/2" do
    test "only after approval; turns the owner's location and the brand on and off" do
      {user, lead, brand} = owner_brand!()
      assert {:error, :invalid, "Approve the owner first."} = Brands.go_live(brand.id, true)

      {:ok, _} = Brands.approve_owner_brand(brand.id, nil, [])
      assert {:ok, %Brand{is_active: true, accept_online_orders: true}} = Brands.go_live(brand.id, true)
      assert Repo.get!(BrandLocation, lead.data["location_id"]).is_active
      assert Brands.owner_view(user).state == :live

      assert {:ok, %Brand{is_active: false}} = Brands.go_live(brand.id, false)
      assert Brands.owner_view(user).state == :approved
    end

    test "a chain: the other locations are untouched, and the brand stays on while one is live" do
      {_user, lead, pending} = owner_brand!()
      chain = existing_brand!("Ben's Pho", %{is_active: true})
      other = location!(chain, %{zip_code: "10001", is_active: true})
      {:ok, _} = Brands.approve_owner_brand(pending.id, nil, attach_to: chain.id)

      assert {:ok, _} = Brands.go_live(chain.id, true)
      assert {:ok, %Brand{is_active: true}} = Brands.go_live(chain.id, false)
      refute Repo.get!(BrandLocation, lead.data["location_id"]).is_active
      assert Repo.reload!(other).is_active
    end
  end

  describe "update_owner_store/2" do
    test "street and suite always; the name only before approval" do
      {user, _lead, brand} = owner_brand!()

      assert {:ok, location} = Brands.update_owner_store(user, %{"street" => "500 K St NE", "suite" => "", "name" => "Ben's Noodles"})
      assert location.address == "500 K St NE"
      assert Repo.reload!(brand).name == "Ben's Noodles"
      assert {:error, :invalid, _} = Brands.update_owner_store(user, %{"street" => "500 K St NE, Washington DC 20002"})

      {:ok, _} = Brands.approve_owner_brand(brand.id, nil, [])
      assert {:ok, _} = Brands.update_owner_store(user, %{"street" => "500 K St NE", "name" => "Other"})
      assert Repo.reload!(brand).name == "Ben's Noodles"
    end
  end
end
