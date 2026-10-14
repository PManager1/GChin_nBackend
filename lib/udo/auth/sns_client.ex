defmodule Udo.Auth.SnsClient do
  @moduledoc """
  Text messages over AWS SNS (Publish, Query API, signed with `Req`'s `aws_sigv4`).

  Keys come from `config :udo, :sms` (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`).
  Tests stub the HTTP layer with `Req.Test` via `config :udo, :sns_req_options`.
  """
  require Logger

  @region "us-east-1"
  @endpoint "https://sns.#{@region}.amazonaws.com/"

  @doc "Sends the sign-in code. Supabase made it; we only deliver it."
  def send_otp(phone, otp) do
    publish(
      phone,
      "#{Udo.SiteVariables.company_name()}: Your verification code is #{otp}. Valid for 10 minutes. Msg & data rates may apply. Reply STOP to cancel."
    )
  end

  @doc "Sends `message` to `phone` as a transactional SMS from our 10DLC number."
  def publish(phone, message) do
    cfg = Application.get_env(:udo, :sms, [])
    phone = Udo.Auth.SupabaseClient.format_phone(phone)

    form = [
      {"Action", "Publish"},
      {"Version", "2010-03-31"},
      {"PhoneNumber", phone},
      {"Message", message},
      {"MessageAttributes.entry.1.Name", "AWS.SNS.SMS.SMSType"},
      {"MessageAttributes.entry.1.Value.DataType", "String"},
      {"MessageAttributes.entry.1.Value.StringValue", "Transactional"},
      {"MessageAttributes.entry.2.Name", "AWS.MM.SMS.OriginationNumber"},
      {"MessageAttributes.entry.2.Value.DataType", "String"},
      {"MessageAttributes.entry.2.Value.StringValue", cfg[:origination_number] || "+12704861230"}
    ]

    # Supabase drops the hook after ~5s, so no retries and a short timeout.
    opts =
      [
        method: :post,
        url: @endpoint,
        form: form,
        aws_sigv4: [
          service: :sns,
          region: @region,
          access_key_id: cfg[:aws_access_key_id] || "",
          secret_access_key: cfg[:aws_secret_access_key] || ""
        ],
        receive_timeout: 4_000,
        retry: false
      ]
      |> Keyword.merge(req_options())

    case Req.request(opts) do
      {:ok, %Req.Response{status: 200}} ->
        # Never log the number (CLAUDE.md).
        Logger.info("[sms] sent")
        :ok

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:sns, status, body}}

      {:error, exception} ->
        {:error, {:sns, exception}}
    end
  end

  defp req_options, do: Application.get_env(:udo, :sns_req_options, [])
end
