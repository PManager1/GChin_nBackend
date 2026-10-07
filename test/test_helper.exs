ExUnit.start()
Mox.defmock(Udo.PaymentsMock, for: Udo.Payments.Adapter)
Udo.CatalogSchema.ensure!()
Ecto.Adapters.SQL.Sandbox.mode(Udo.Repo, :manual)
