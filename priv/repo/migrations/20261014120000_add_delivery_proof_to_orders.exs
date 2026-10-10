defmodule Udo.Repo.Migrations.AddDeliveryProofToOrders do
  use Ecto.Migration

  # Additive only. Proof of delivery from the driver app (Udo.Picking.deliver/3):
  # the Cloudflare R2 photo, the driver's note to the customer, and (admin only)
  # why there's no photo. All nil on orders delivered before this existed.
  def change do
    alter table(:orders) do
      add :delivery_photo_url, :text
      add :delivery_proof_note, :text
      add :delivery_no_photo_reason, :text
    end
  end
end
