defmodule SignedWebhookInbox.Router do
  use Plug.Router

  require Logger

  alias SignedWebhookInbox.{Inbox, Signature}

  @max_body_bytes 64 * 1024
  @id_pattern ~r/\A[A-Za-z0-9_.:-]{1,128}\z/

  plug(:match)
  plug(:dispatch)

  post "/webhooks/acme" do
    case read_body(conn, length: @max_body_bytes + 1, read_timeout: 5_000) do
      {:ok, body, conn} when byte_size(body) <= @max_body_bytes ->
        receive_event(conn, body)

      {_, body, conn} when byte_size(body) > @max_body_bytes ->
        reject_incomplete(conn, 413, :body_too_large)

      {:more, _body, conn} ->
        reject_incomplete(conn, 408, :body_read_timeout)

      {:error, :timeout} ->
        reject(conn, 408, :body_read_timeout)

      {:error, _reason} ->
        reject(conn, 400, :body_read_failed)
    end
  end

  match _ do
    reply(conn, 404, %{error: :not_found})
  end

  defp receive_event(conn, body) do
    secret = Application.fetch_env!(:signed_webhook_inbox, :webhook_secret)
    tenant = Application.fetch_env!(:signed_webhook_inbox, :tenant_id)

    with :ok <- verify_signature(conn, body, secret),
         {:ok, event_id, payload} <- decode_order(body),
         {:ok, result} <- Inbox.accept(tenant, event_id, payload) do
      reply(conn, 200, %{status: result})
    else
      {:error, :invalid_signature} -> reject(conn, 401, :invalid_signature)
      {:error, :invalid_payload} -> reject(conn, 422, :invalid_payload)
      {:error, :storage_unavailable} -> reject(conn, 503, :storage_unavailable)
    end
  end

  defp verify_signature(conn, body, secret) do
    Signature.verify(
      get_req_header(conn, "x-acme-timestamp"),
      get_req_header(conn, "x-acme-signature"),
      body,
      secret
    )
  end

  defp decode_order(body) do
    with {:ok, %{"event_id" => id, "order_id" => order, "type" => "order.created"} = payload} <-
           Jason.decode(body),
         true <- valid_id?(id) and valid_id?(order) do
      {:ok, id, payload}
    else
      _ -> {:error, :invalid_payload}
    end
  end

  defp valid_id?(id), do: is_binary(id) and Regex.match?(@id_pattern, id)

  defp reject_incomplete(conn, status, reason) do
    # Close HTTP/1 connections so Bandit does not drain an unread body for reuse.
    conn =
      if get_http_protocol(conn) in [:"HTTP/1.0", :"HTTP/1.1"] do
        put_resp_header(conn, "connection", "close")
      else
        conn
      end

    reject(conn, status, reason)
  end

  defp reject(conn, status, reason) do
    # Log a fixed reason code and never inspect the connection or request.
    Logger.warning("Acme webhook rejected: #{reason}")
    reply(conn, status, %{error: reason})
  end

  defp reply(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
