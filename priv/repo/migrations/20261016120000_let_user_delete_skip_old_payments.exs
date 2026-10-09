defmodule Udo.Repo.Migrations.LetUserDeleteSkipOldPayments do
  use Ecto.Migration

  # payments and transactions are old Go backend (BK) tables. Their user_id pointed at
  # profiles with ON DELETE RESTRICT, so the database would refuse "Delete account" for
  # anyone with a row there. Now the row stays and stops pointing to the deleted person.
  # Guarded with IF EXISTS: these tables aren't in the test DB.

  def up do
    execute """
    DO $$
    BEGIN
      IF to_regclass('public.payments') IS NOT NULL THEN
        ALTER TABLE payments ALTER COLUMN user_id DROP NOT NULL;
        ALTER TABLE payments DROP CONSTRAINT IF EXISTS payments_user_id_fkey;
        ALTER TABLE payments ADD CONSTRAINT payments_user_id_fkey
          FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE SET NULL;
      END IF;

      IF to_regclass('public.transactions') IS NOT NULL THEN
        ALTER TABLE transactions DROP CONSTRAINT IF EXISTS transactions_user_id_fkey;
        ALTER TABLE transactions ADD CONSTRAINT transactions_user_id_fkey
          FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE SET NULL;
      END IF;
    END $$;
    """
  end

  def down do
    execute """
    DO $$
    BEGIN
      IF to_regclass('public.payments') IS NOT NULL THEN
        ALTER TABLE payments DROP CONSTRAINT IF EXISTS payments_user_id_fkey;
        ALTER TABLE payments ADD CONSTRAINT payments_user_id_fkey
          FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
        ALTER TABLE payments ALTER COLUMN user_id SET NOT NULL;
      END IF;

      IF to_regclass('public.transactions') IS NOT NULL THEN
        ALTER TABLE transactions DROP CONSTRAINT IF EXISTS transactions_user_id_fkey;
        ALTER TABLE transactions ADD CONSTRAINT transactions_user_id_fkey
          FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE RESTRICT;
      END IF;
    END $$;
    """
  end
end
