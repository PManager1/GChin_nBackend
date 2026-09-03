# Bug: Sign-in modal login does not update UI (user dropdown not shown)

## Root Cause

In `lib/udo/auth.ex`, there are **two definitions** of `generate_session_token/1`:

1. **Lines 59-61** — delegates to `Udo.Accounts.generate_user_session_token/1` (just returns a random string, no DB record)
2. **Lines 75-79** — generates a token, stores it on the user record's `session_token` field, returns it

Elixir uses the **last definition**, so lines 75-79 override lines 59-61. This causes a broken authentication chain:

```
verify_otp → login_token → SessionController.create
  → Udo.Auth.generate_session_token(user)  ← uses lines 75-79
  → stores token on user.session_token field (NOT in user_tokens table)
  → put_session(:user_token, token) → redirect to /
  → on_mount calls Udo.Auth.get_user_by_session_token(token)
  → queries user_tokens table for token  ← no record exists!
  → returns nil → current_user = nil → UI never updates
```

The `get_user_by_session_token/1` function (lines 82-93) queries the `user_tokens` table:
```elixir
Repo.one(
  from ut in Udo.Accounts.UserToken,
  where: ut.token == ^token,
  join: u in assoc(ut, :user),
  select: u
)
```

But `generate_session_token` (lines 75-79) never creates a `UserToken` record — it only updates the user's `session_token` field. So the lookup always returns `nil`.

## Fix

Remove the duplicate `generate_session_token/1` function at lines 75-79 in `lib/udo/auth.ex`.

This will make the remaining `generate_session_token/1` (lines 59-61) delegate to `Udo.Accounts.generate_user_session_token/1`. However, that function also just returns a random string without creating a `UserToken` record.

**The complete fix requires:**

### 1. Fix `Udo.Accounts.generate_user_session_token/1` to create a proper `UserToken` record

In `lib/udo/accounts.ex`, replace the stub at lines 34-38:

```elixir
@doc "Generates a session token string for authenticating standard HTTP requests."
def generate_user_session_token(_user) do
  Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
end
```

With:

```elixir
@doc "Generates a session token and stores it in the user_tokens table."
def generate_user_session_token(user) do
  {token, user_token} = Udo.Accounts.UserToken.build_session_token(user)
  Repo.insert!(user_token)
  token
end
```

### 2. Remove the duplicate `generate_session_token/1` in `Udo.Auth`

Delete lines 75-79 from `lib/udo/auth.ex`:

```elixir
# DELETE these lines:
def generate_session_token(user) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    user |> Ecto.Changeset.change(session_token: token) |> Repo.update!()
    token
end
```

### 3. Verify the `UserToken` struct has `build_session_token/1`

Check if `Udo.Accounts.UserToken` has a `build_session_token/1` function. If not, add it to `lib/udo/schemas/user_token.ex`:

```elixir
@doc "Builds a session token and its raw string for the given user."
def build_session_token(user) do
  token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  user_token = %UserToken{token: token, context: "session", user_id: user.id}
  {token, user_token}
end
```

## File Changes

| File | Change |
|------|--------|
| `lib/udo/accounts.ex` | Replace `generate_user_session_token/1` to create `UserToken` record |
| `lib/udo/auth.ex` | Delete duplicate `generate_session_token/1` at lines 75-79 |
| `lib/udo/schemas/user_token.ex` | Add `build_session_token/1` if missing |

## Validation

After applying the fix:
1. User signs in via the modal (enter phone → enter OTP → verify)
2. Hidden form submits to `/session` → creates session token in DB → redirects to `/`
3. `on_mount(:mount_current_user)` runs → `get_user_by_session_token` finds the token in `user_tokens` table → returns user
4. `current_user` is set on socket → passed to `HeaderComponent`
5. UI updates: sign-in button disappears, user dropdown appears

Run `mix precommit` after changes.
