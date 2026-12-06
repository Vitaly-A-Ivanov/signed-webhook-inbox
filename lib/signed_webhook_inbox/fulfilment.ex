defmodule SignedWebhookInbox.Fulfilment do
  @moduledoc false

  @app :signed_webhook_inbox
  @max_retry_after_seconds 86_400

  def send_order(event) do
    options = [
      url: Application.fetch_env!(@app, :downstream_url),
      auth: {:bearer, Application.fetch_env!(@app, :downstream_token)},
      headers: [{"idempotency-key", event.id}],
      json: event.payload,
      retry: false,
      redirect: false,
      raw: true,
      # Only the status and headers affect delivery. Stop reading at the first body chunk.
      into: fn {:data, _chunk}, acc -> {:halt, acc} end,
      connect_options: [timeout: 5_000],
      receive_timeout: 5_000
    ]

    options
    |> Keyword.merge(Application.get_env(@app, :downstream_adapter, []))
    |> Req.post()
    |> classify()
  end

  defp classify({:ok, %{status: status}}) when status in 200..299, do: :ok

  defp classify({:ok, %{status: status} = response})
       when status in [408, 429] or status in 500..599,
       do: {:retry, "http_#{status}", retry_after(response)}

  defp classify({:ok, %{status: status}}), do: {:fail, "http_#{status}"}
  defp classify({:error, %Req.TransportError{reason: :timeout}}), do: {:retry, "timeout", nil}
  defp classify({:error, _error}), do: {:retry, "transport_error", nil}

  defp retry_after(response) do
    with [_value] <- Req.Response.get_header(response, "retry-after"),
         milliseconds when is_integer(milliseconds) <- Req.Response.get_retry_after(response) do
      min(div(milliseconds + 999, 1000), @max_retry_after_seconds)
    else
      _ -> nil
    end
  rescue
    _error in [ArgumentError, CaseClauseError] -> nil
  end
end
