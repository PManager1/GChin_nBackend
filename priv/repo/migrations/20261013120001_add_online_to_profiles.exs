defmodule Udo.Repo.Migrations.AddOnlineToProfiles do
  use Ecto.Migration

  # Additive only. The worker "Online" switch (IP and AP), saved on the server so offer
  # pushes go only to online workers. `profiles` came from Supabase, not from these
  # migrations, so the columns are added with IF NOT EXISTS.
  def up do
    execute "ALTER TABLE profiles ADD COLUMN IF NOT EXISTS is_online boolean NOT NULL DEFAULT false"
    execute "ALTER TABLE profiles ADD COLUMN IF NOT EXISTS online_at timestamp(0)"
  end

  def down do
    execute "ALTER TABLE profiles DROP COLUMN IF EXISTS online_at"
    execute "ALTER TABLE profiles DROP COLUMN IF EXISTS is_online"
  end
end
