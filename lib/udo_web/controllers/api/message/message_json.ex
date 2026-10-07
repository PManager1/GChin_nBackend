defmodule UdoWeb.Api.MessageJSON do
  def threads(%{threads: threads}) do
    %{data: threads}
  end

  def index(%{messages: messages} = assigns) do
    %{data: Enum.map(messages, &message_data/1)}
    |> put_meta(assigns)
  end

  def show(%{message: message} = assigns) do
    %{data: message_data(message)}
    |> put_meta(assigns)
  end

  # Chat image counts (image_count, image_limit, images_remaining) when the controller passes them.
  defp put_meta(json, %{meta: meta}), do: Map.put(json, :meta, meta)
  defp put_meta(json, _assigns), do: json

  defp message_data(message) do
    %{
      id: message.id,
      order_id: message.order_id,
      sender_id: message.sender_id,
      recipient_id: message.recipient_id,
      sender_role: message.sender_role,
      sender_name: Udo.Messages.sender_name(message),
      body: message.body,
      image_url: message.image_url,
      read_at: message.read_at,
      inserted_at: message.inserted_at,
      kind: message.kind,
      line_id: message.line_id,
      line: line(message)
    }
  end

  # The order line a message is about, for its thumbnail ("Butter", photo).
  defp line(%{line_id: line_id, order: %Udo.Orders.Order{items_snapshot: items}}) when is_binary(line_id) do
    case Enum.find(items || [], &(&1["line_id"] == line_id)) do
      nil -> nil
      item -> %{name: item["name"], image_url: item["image_url"], substitute: substitute(item["substitute"])}
    end
  end

  defp line(_message), do: nil

  # The product offered instead, so a replacement line shows both photos.
  defp substitute(%{} = sub), do: %{name: sub["name"], image_url: sub["image_url"]}
  defp substitute(_), do: nil
end
