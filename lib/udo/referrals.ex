defmodule Udo.Referrals do
  @moduledoc """
  Referral codes. Every user has one active code (`users.referral_code`); the code
  they had before their last change (`users.previous_code`) still resolves to them.
  A person who signs up with a code gets one `referrals` row, which starts pending
  and becomes qualified once they do something real.
  """
  import Ecto.Query

  alias Udo.Accounts.User
  alias Udo.Repo

  # ---------------------------------------------------------------------------
  # Banned words ("config"): custom codes can't be a reserved word or contain
  # profanity; random codes can't contain either.
  # ---------------------------------------------------------------------------

  @reserved ~w(
    ADMIN ADMINISTRATOR BIGSHIFT BIG-SHIFT SUPPORT HELP STAFF TEAM OFFICIAL SECURITY
    ROOT SYSTEM API APP WWW MAIL BILLING PAYMENTS REFUND FREE PROMO TEST NULL UNDEFINED
    DOORDASH UBEREATS UBER INSTACART GRUBHUB POSTMATES GOPUFF SEAMLESS CAVIAR SHIPT
  )

  # Blocked anywhere in a code (hyphens ignored): "XFUCKX" and "FU-CK" are both caught.
  @profanity_anywhere ~w(
    FUCK FCK SHIT CUNT PUSSY TWAT WANK BITCH SLUT WHORE PORN NIGG NGGR HITLER KKK RETARD
  )

  # Short words blocked only as a whole code or a whole hyphen-separated part, so real
  # names still work: BASS-PRO, ESSEX-DELI, PEACOCK-CAFE, GRAPE-JUICE, CANAL-ST.
  # Random codes (no hyphens) avoid them anywhere.
  @profanity_words ~w(
    ASS CUM SEX ANAL ANUS COCK DICK FAG DYKE NAZI NAZ XXX WTF STFU PISS SUCK RAPE FUK
    HTLR NGGA BASTARD
  )

  # No O, 0, I, 1 or L: they are easy to misread on a printed QR card.
  @alphabet ~c"ABCDEFGHJKMNPQRSTUVWXYZ23456789"
  @code_length 7
  @max_tries 10

  @doc "Reserved words a custom code can't be."
  def reserved_words, do: @reserved

  @doc """
  True when the code is a reserved word or contains profanity. `strict: true` (random
  codes) also rejects the short words anywhere in the code, not just as a whole part.
  """
  def blocked?(code, opts \\ []) do
    code = String.upcase(code)
    flat = String.replace(code, "-", "")
    parts = String.split(code, "-")
    short_words = if opts[:strict], do: &String.contains?(flat, &1), else: &(&1 in parts or &1 == flat)

    code in @reserved or flat in @reserved or
      Enum.any?(@profanity_anywhere, &String.contains?(flat, &1)) or
      Enum.any?(@profanity_words, short_words)
  end

  # ---------------------------------------------------------------------------
  # Random codes
  # ---------------------------------------------------------------------------

  @doc """
  A new random code like "K7M2QX4": 7 characters from the safe alphabet, from a
  cryptographically secure source. Skips banned and taken codes. Used as the
  `autogenerate` of `User.referral_code`, so every new user gets one.
  """
  def generate_code, do: generate_code(@max_tries)

  defp generate_code(0), do: raise("could not find a free referral code")

  defp generate_code(tries) do
    code = random_code()
    if blocked?(code, strict: true) or taken?(code), do: generate_code(tries - 1), else: code
  end

  defp random_code do
    size = length(@alphabet)

    for <<byte <- :crypto.strong_rand_bytes(@code_length)>>, into: "" do
      <<Enum.at(@alphabet, rem(byte, size))>>
    end
  end

  @doc "True when any user has this code as their active or previous code."
  def taken?(code) do
    code = String.upcase(code)
    Repo.exists?(from u in User, where: u.referral_code == ^code or u.previous_code == ^code)
  end

  @doc """
  The user, with a code. Users made before referral codes existed (and not yet
  backfilled) get one now.
  """
  def ensure_code(%User{referral_code: code} = user) when is_binary(code), do: user

  def ensure_code(%User{} = user) do
    # `is_nil` guard: if another request gave this user a code first, keep that one.
    from(u in User, where: u.id == ^user.id and is_nil(u.referral_code))
    |> Repo.update_all(set: [referral_code: generate_code()])

    Repo.get!(User, user.id)
  end
end
