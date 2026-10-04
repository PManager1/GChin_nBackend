defmodule UdoWeb.Api.MessageJSON do
  def threads(%{threads: threads}) do
    %{data: threads}
  end

  def index(%{messages: messages}) do
    %{data: Enum.map(messages, &message_data/1)}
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
            sender_role: any()
          }
        }
  def show(%{message: message}) do
    %{data: message_data(message)}
  end

  defp message_data(message) do
    %{
      id: message.id,
      order_id: message.order_id,
      sender_id: message.sender_id,
      recipient_id: message.recipient_id,
      sender_role: message.sender_role,
      body: message.body,
      image_url: message.image_url,
      read_at: message.read_at,
      inserted_at: message.inserted_at
    }
  end
end
