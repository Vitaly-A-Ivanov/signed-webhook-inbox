defmodule SignedWebhookInbox.Signature do
  @moduledoc false

  @tolerance_seconds 300

  def verify([timestamp], [signature], body, secret)
      when byte_size(timestamp) in 1..12 and byte_size(signature) == 64 do
    with {seconds, ""} <- Integer.parse(timestamp),
         true <- Integer.to_string(seconds) == timestamp,
         true <- abs(System.os_time(:second) - seconds) <= @tolerance_seconds,
         {:ok, supplied_mac} <- Base.decode16(signature, case: :mixed),
         expected_mac = :crypto.mac(:hmac, :sha256, secret, [timestamp, ".", body]),
         true <- Plug.Crypto.secure_compare(expected_mac, supplied_mac) do
      :ok
    else
      _ -> {:error, :invalid_signature}
    end
  end

  def verify(_timestamp, _signature, _body, _secret), do: {:error, :invalid_signature}
end
