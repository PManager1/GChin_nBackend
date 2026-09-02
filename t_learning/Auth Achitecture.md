Auth Architecture : 


Architecture
Udo.Auth (context — shared, no HTTP)
  ├── send_otp(mode, identifier)
  ├── verify_otp(mode, identifier, code) -> {:ok, login_token} | {:error, reason}
  ├── exchange_login_token(token) -> {:ok, user}
  └── generate_session_token(user)
        │
        ├── called directly by HeaderComponent (LiveComponent) ──> web, via phx-trigger-action + SessionController (sets cookie)
        │
        └── called directly by AuthController (new, REST) ──> mobile, returns JSON bearer token



