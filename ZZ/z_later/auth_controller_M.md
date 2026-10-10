1. The String.to_existing_atom/1 crash
If a client sends an unexpected string for mode that isn't already loaded as an atom in Elixir's atom table, String.to_existing_atom/1 will throw an ArgumentError and crash the request with a 500 error. It is much safer to use explicit pattern matching or a case statement:

Elixir
mode = case params["mode"] do
  "phone" -> :phone
  "email" -> :email
  _ -> nil
end


2. Token Persistence (The Database Insert)
If Udo.Accounts.generate_user_session_token/2 (or your build_session_token/2) only creates the struct in memory and does not insert it into the user_tokens table, the token will never be saved to the database. When the mobile app sends that token back in the Authorization: Bearer header, your lookup will fail because the record doesn't exist.

Make sure your token creation function inserts it into the repo, or do it right inside the controller:

Elixir
{token, user_token} = Udo.Accounts.UserToken.build_session_token(user, "mobile")
Repo.insert!(user_token)
