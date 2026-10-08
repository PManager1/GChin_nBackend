defmodule UdoWeb.CartChannelTest do
  use UdoWeb.ChannelCase

  import Udo.CatalogFixtures
  import Udo.ChatFixtures, only: [user!: 0]

  alias Udo.Carts
  alias UdoWeb.UserSocket

  defp socket_for(user) do
    token = Udo.Accounts.generate_user_session_token(user)
    {:ok, socket} = connect(UserSocket, %{}, connect_info: %{x_headers: [{"x-auth-token", token}]})
    socket
  end

  setup do
    user = user!()
    store = store!()
    {:ok, user: user, store: store, milk: product!(store, "Milk", "3.49")}
  end

  test "the owner joins with the topic the apps build; app and web writes are pushed", %{user: user, store: store, milk: milk} do
    # The apps send the string id they got at sign-in.
    {:ok, _reply, _socket} = subscribe_and_join(socket_for(user), "cart:" <> to_string(user.id), %{})

    # An app write (PUT /carts/:brand_id/items)...
    {:ok, _} = Carts.set_line(user.id, store, Udo.Products.cart_rows(store.id, [milk.product.id])[milk.product.id], 2)
    store_id = store.id
    assert_push "cart_updated", %{brand_id: ^store_id}

    # ...and a web write (the drawer's stepper).
    {:ok, _} = Carts.set_quantity(user.id, store.id, milk.product.id, 0)
    assert_push "cart_updated", %{brand_id: ^store_id}
  end

  test "another user's cart topic is refused", %{user: user} do
    other = user!()
    assert {:error, %{reason: "unauthorized"}} = subscribe_and_join(socket_for(other), "cart:" <> to_string(user.id), %{})
  end

  test "someone else's writes are never pushed to this user", %{user: user, store: store, milk: milk} do
    {:ok, _reply, _socket} = subscribe_and_join(socket_for(user), "cart:" <> to_string(user.id), %{})
    other = user!()
    {:ok, _} = Carts.set_line(other.id, store, Udo.Products.cart_rows(store.id, [milk.product.id])[milk.product.id], 1)
    refute_push "cart_updated", _
  end
end
