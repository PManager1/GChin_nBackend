defmodule Udo.Repo.Migrations.ReferralCodeNotNull do
  use Ecto.Migration

  # Referral codes, step 2 of 2. Run AFTER the referral code is deployed: gives a code
  # to users the old code created in between, then makes the code required.
  def up do
    execute """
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

    execute "ALTER TABLE users ALTER COLUMN referral_code SET NOT NULL"
  end

  def down do
    execute "ALTER TABLE users ALTER COLUMN referral_code DROP NOT NULL"
  end
end
