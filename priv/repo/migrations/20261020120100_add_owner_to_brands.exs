defmodule Udo.Repo.Migrations.AddOwnerToBrands do
  use Ecto.Migration

  # The restaurant owner who claimed the brand (/owner, /claimstore → /merchant setup), and when
  # Jay approved them on /a/leads. Both empty for every brand that existed before.
  # "if_not_exists" because the columns were also added by hand in Supabase; safe to re-run.
  def change do
    alter table(:brands) do
      add_if_not_exists :owner_user_id, :binary_id
      add_if_not_exists :owner_approved_at, :utc_datetime
    end

    create_if_not_exists index(:brands, [:owner_user_id])
  end
end