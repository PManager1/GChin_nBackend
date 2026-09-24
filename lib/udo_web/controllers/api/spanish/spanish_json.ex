defmodule UdoWeb.Api.SpanishJSON do
  alias Udo.Spanish

  def index(%{words: words}) do
    %{data: for(word <- words, do: data(word))}
  end

  def show(%{word: word}) do
    %{data: data(word)}
  end

  # Single-word keys on purpose: they decode the same on iOS whether or not
  # APIClient converts snake_case, so there's no key-casing mismatch.
  defp data(%Spanish{} = word) do
    %{
      id: word.id,
      english: word.english,
      spanish: word.spanish,
      sentence: word.sentence,
      mastery: word.mastery,
      reviews: word.review_count,
      inserted_at: word.inserted_at,
      updated_at: word.updated_at
    }
  end
end
