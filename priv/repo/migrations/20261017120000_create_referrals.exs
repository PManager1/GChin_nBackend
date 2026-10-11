defmodule Udo.Repo.Migrations.CreateReferrals do
  use Ecto.Migration

  # Referral codes, step 1 of 2. Run BEFORE deploying the referral code.
  # The new user columns stay nullable here: the old code still running on prod
  # creates users without a code. 20261017120100 fills any it missed and sets NOT NULL.
  def up do
    alter table(:users) do
      add :referral_code, :string, size: 30
      # The code before the last change; still resolves, so printed QR codes keep working.
      add :previous_code, :string, size: 30
      # Last custom change (one per 30 days). Null until the user picks their own code.
      add :referral_code_changed_at, :utc_datetime_usec
      # Set by an admin: the code stops working (the link still lets people sign up).
      add :referral_disabled_at, :utc_datetime_usec
    end

    create unique_index(:users, [:referral_code])
    create unique_index(:users, [:previous_code], where: "previous_code IS NOT NULL")

    # One row per referred person.
    create table(:referrals) do
      add :referrer_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :referred_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :code_used, :string, size: 30, null: false
      add :referrer_role, :string, size: 20, null: false
      add :referred_role, :string, size: 20, null: false
      add :status, :string, size: 12, null: false, default: "pending"
      add :source, :string, size: 10, null: false
      add :note, :text
      add :reviewed_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :referred_at, :utc_datetime_usec, null: false, default: fragment("now()")
      add :qualified_at, :utc_datetime_usec
      add :qualified_by, :string, size: 12
      add :qualifying_order_id, references(:orders, type: :binary_id, on_delete: :nilify_all)
      add :rejected_at, :utc_datetime_usec
      add :flagged_at, :utc_datetime_usec
      # Personal data: keep ~90 days for fraud review, then set to NULL (job not built yet).
      add :signup_ip, :string, size: 45

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:referrals, :referrals_status, check: "status IN ('pending','qualified','rejected')")
    create constraint(:referrals, :referrals_source, check: "source IN ('qr','link','manual')")
    create constraint(:referrals, :referrals_qualified_by, check: "qualified_by IN ('order','delivery','admin')")
    create constraint(:referrals, :referrals_no_self, check: "referrer_id <> referred_id")

    create unique_index(:referrals, [:referred_id], name: :referrals_referred_id_uniq)
    create index(:referrals, [:referrer_id, :status], name: :referrals_referrer_status_idx)
    create index(:referrals, [:status, :referred_at])

    # Admin name search (/admin/refer). `profiles` came from Supabase, so only index
    # the columns that exist.
    execute "CREATE EXTENSION IF NOT EXISTS pg_trgm"

    execute """
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_name = 'profiles' AND column_name = 'first_name')
         AND EXISTS (SELECT 1 FROM information_schema.columns
                     WHERE table_name = 'profiles' AND column_name = 'last_name') THEN
        CREATE INDEX IF NOT EXISTS profiles_full_name_trgm_idx ON profiles
          USING gin ((lower(coalesce(first_name, '') || ' ' || coalesce(last_name, ''))) gin_trgm_ops);
      END IF;
      IF EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_name = 'profiles' AND column_name = 'name') THEN
        CREATE INDEX IF NOT EXISTS profiles_name_trgm_idx ON profiles
          USING gin ((lower(coalesce(name, ''))) gin_trgm_ops);
      END IF;
    END $$
    """

    execute backfill_sql()
  end

  def down do
    execute "DROP INDEX IF EXISTS profiles_name_trgm_idx"
    execute "DROP INDEX IF EXISTS profiles_full_name_trgm_idx"
    drop table(:referrals)
    drop index(:users, [:previous_code])
    drop index(:users, [:referral_code])

    alter table(:users) do
      remove :referral_disabled_at
      remove :referral_code_changed_at
      remove :previous_code
      remove :referral_code
    end
  end

  # Gives every user without a code a random 7-character code (same alphabet and
  # banned words as Udo.Referrals.generate_code/0). The same block is in 20261017120100.
  def backfill_sql do
    """
    DO $$
    DECLARE
      alphabet text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
      r record;
      c text;
      tries int;
    BEGIN
      FOR r IN SELECT id FROM users WHERE referral_code IS NULL LOOP
        tries := 0;
        LOOP
          tries := tries + 1;
          IF tries > 20 THEN RAISE EXCEPTION 'could not find a free referral code'; END IF;
          SELECT string_agg(substr(alphabet, 1 + floor(random() * 31)::int, 1), '')
            INTO c FROM generate_series(1, 7);
          CONTINUE WHEN c ~ '(FUCK|FUK|FCK|CUNT|FAG|DYKE|ASS|CUM|SEX|RAPE|ANUS|TWAT|WANK|PUSSY|SUCK|DCK|NAZ|KKK|XXX|WTF|STFU|HTLR|NGGR|NGGA|BASTARD)';
          EXIT WHEN NOT EXISTS (SELECT 1 FROM users WHERE referral_code = c OR previous_code = c);
        END LOOP;
        UPDATE users SET referral_code = c WHERE id = r.id;
      END LOOP;
    END $$
    """
  end
end
