defmodule Udo.Accounts do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Accounts.User

  @doc "Finds a user by phone number."
  def get_by_phone(phone) when is_binary(phone) do
    Repo.get_by(User, phone: phone)
  end

  @doc "Lazily creates a user record when they verify via phone for the first time."
  def create_user_by_phone(phone) when is_binary(phone) do
    %User{}
    |> User.phone_changeset(%{phone: phone})
    |> Repo.insert()
  end

  @doc "Finds a user by email address."
  def get_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  @spec create_user_by_email(binary()) :: any()
  @doc "Lazily creates a user record when they verify via email for the first time."
  def create_user_by_email(email) when is_binary(email) do
    %User{}
    |> User.email_changeset(%{email: email})
    |> Repo.insert()
  end

  @doc "Fetches a user by ID or raises if not found."
  def get_user!(id), do: Repo.get!(User, id)

  @doc "Generates a session token string for authenticating standard HTTP requests."
  def generate_user_session_token(_user) do
    # Creates a random secure base64 string for the session cookie
    Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  end
end
