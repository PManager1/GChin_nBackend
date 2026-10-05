defmodule UdoWeb.Api.MessageJSON do
  def threads(%{threads: threads}) do
    %{data: threads}
  end

  def index(%{messages: messages} = assigns) do
    %{data: Enum.map(messages, &message_data/1)}
    |> put_meta(assigns)
  end

  @spec show(%{:message => any(), optional(any()) => any()}) :: %{
          data: %{
            body: any(),
            id: any(),
            image_url: any(),
            inserted_at: any(),
            order_id: any(),
            read_at: any(),
            recipient_id: any(),
            sender_id: any(),
            sender_name: any(),
            sender_role: any()
          }
        }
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
      inserted_at: message.inserted_at
    }
  end
end
