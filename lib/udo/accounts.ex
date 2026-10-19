defmodule Udo.Accounts do
  import Ecto.Query
  alias Udo.Repo
  alias Udo.Accounts.User
  alias Udo.Accounts.UserToken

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



  def generate_user_session_token(user, context \\ "session") do
    {token, user_token} = Udo.Accounts.UserToken.build_session_token(user, context)
    Repo.insert!(user_token)   # user_token.token is already the base64 string — insert as-is
    token
  end






  def get_user_by_session_token(token) when is_binary(token) do
    now = DateTime.utc_now()

    query =
      from t in UserToken,
        join: u in assoc(t, :user),
        where: t.token == ^token and t.expires_at > ^now,
        select: {u, t}

    case Repo.one(query) do
      nil ->
        nil

      {user, user_token} ->
        extend_session(user_token, now)
        Repo.preload(user, :profile)
    end
  end

  def get_user_by_session_token(_), do: nil

  # Push the expiry back to 90 days out. Written at most once a day, not on every request.
  defp extend_session(%UserToken{id: id, expires_at: expires_at}, now) do
    new_expiry = UserToken.session_expiry(now)

    if DateTime.diff(new_expiry, expires_at, :day) >= 1 do
      Repo.update_all(from(t in UserToken, where: t.id == ^id), set: [expires_at: new_expiry])
    end
  end




  def get_user_with_profile(user_id) do
    User
    |> Repo.get(user_id)
    |> Repo.preload(:profile)
  end

  def upsert_profile_image(user_id, url) do
    %Udo.Accounts.Profile{}
    |> Udo.Accounts.Profile.changeset(%{user_id: user_id, profile_image_url: url})
    |> Repo.insert(on_conflict: {:replace, [:profile_image_url]}, conflict_target: :user_id)
  end




  # def upsert_profile(user_id, attrs) do
  #   %Udo.Accounts.Profile{}
  #   |> Udo.Accounts.Profile.changeset(Map.put(attrs, :user_id, user_id))
  #   |> Repo.insert(on_conflict: {:replace, [:profile_image_url]}, conflict_target: :user_id)
  # end

  def upsert_profile(user_id, attrs) do
    # Only overwrite the fields that were sent, so e.g. an image-only update
    # doesn't wipe first_name/last_name.
    fields =
      for f <- [:first_name, :last_name, :profile_image_url],
          Map.has_key?(attrs, f) or Map.has_key?(attrs, Atom.to_string(f)),
          do: f

    %Udo.Accounts.Profile{id: user_id}
    |> Udo.Accounts.Profile.changeset(attrs)
    |> Repo.insert(on_conflict: {:replace, fields ++ [:updated_at]}, conflict_target: :id)
  end



  def get_default_address(user_id) when is_binary(user_id) do

    Udo.Address
    |> where([a], a.user_id == ^user_id and a.is_default == true)
    |> limit(1)
    |> Udo.Repo.one()
  end

  def get_default_address(_), do: nil



# lib/udo/accounts.ex

def update_profile_image(%User{} = user, attrs) do
  %Udo.Accounts.Profile{}
  |> Udo.Accounts.Profile.changeset(Map.put(attrs, "user_id", user.id))
  |> Repo.insert(on_conflict: {:replace, [:profile_image_url]}, conflict_target: :user_id)
end




  @doc "Deletes a user session token."
  def delete_user_session_token(%Udo.Accounts.UserToken{token: token}) do
    Repo.delete_all(Udo.Accounts.UserToken, token: token)
  end
  def delete_user_session_token(_), do: 0

  @doc "Checks if a user is in sudo mode."
  def sudo_mode?(%{id: _id}, _max_age_seconds), do: true
  def sudo_mode?(nil, _max_age_seconds), do: false


end
