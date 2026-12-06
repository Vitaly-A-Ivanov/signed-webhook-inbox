defmodule SignedWebhookInbox.RouterTest do
  use SignedWebhookInbox.DataCase

  import ExUnit.CaptureLog
  import Plug.Conn
  import Plug.Test

  alias SignedWebhookInbox.{DeliveryWorker, Router}

  @secret "fake-acme-shared-secret"
  @body ~s({"event_id":"evt-1", "type":"order.created", "order_id":"order-1"})

  test "accepts a valid signature over the original bytes" do
    assert %{status: 200, resp_body: ~s({"status":"accepted"})} = submit(@body)

    assert [%WebhookEvent{tenant_id: "demo", provider_event_id: "evt-1", status: :pending}] =
             Repo.all(WebhookEvent)
  end

  test "rejects a signature made with a different secret" do
    timestamp = System.os_time(:second)
    assert request(@body, timestamp, sign(@body, timestamp, "fake-wrong-secret")).status == 401
    refute_enqueued(worker: DeliveryWorker)
  end

  test "rejects changes to the raw body even when the JSON is equivalent" do
    timestamp = System.os_time(:second)
    assert request(@body <> "\n", timestamp, sign(@body, timestamp)).status == 401
  end

  test "rejects expired and far-future timestamps" do
    now = System.os_time(:second)
    assert submit(@body, now - 3600).status == 401
    assert submit(@body, now + 3600).status == 401
  end

  test "rejects missing signature and missing timestamp" do
    timestamp = System.os_time(:second)
    assert request(@body, timestamp, nil).status == 401
    assert request(@body, nil, sign(@body, timestamp)).status == 401
  end

  test "rejects malformed JSON and invalid order envelopes" do
    for body <- ["{", "[]", ~s({"event_id":"evt-1"}), String.replace(@body, "evt-1", "")] do
      assert submit(body).status == 422
    end

    assert Repo.aggregate(WebhookEvent, :count) == 0
    refute_enqueued(worker: DeliveryWorker)
  end

  test "rejects JSON that PostgreSQL cannot store" do
    body = ~S({"event_id":"evt-1","type":"order.created","order_id":"order-1","note":"\u0000"})
    assert submit(body).status == 422
    assert Repo.aggregate(WebhookEvent, :count) == 0
  end

  test "accepts exactly 64 KiB and rejects a larger body" do
    body = String.pad_trailing(@body, 65_536)
    assert submit(body).status == 200
    rejected = submit(body <> String.duplicate("!", 4096))
    assert rejected.status == 413
    assert get_resp_header(rejected, "connection") == ["close"]
  end

  test "acknowledges a duplicate without changing the original row or enqueuing again" do
    assert submit(@body).status == 200
    duplicate = String.replace(@body, "order-1", "order-2")
    assert %{status: 200, resp_body: ~s({"status":"duplicate"})} = submit(duplicate)

    assert [%WebhookEvent{id: id, payload: %{"order_id" => "order-1"}}] = Repo.all(WebhookEvent)
    assert [%Oban.Job{args: %{"event_id" => ^id}}] = all_enqueued(worker: DeliveryWorker)
  end

  test "rolls back the event if the database rejects the job" do
    Repo.query!(
      "ALTER TABLE webhook_inbox.oban_jobs ADD CONSTRAINT reject_job CHECK (false) NOT VALID"
    )

    assert %{status: 503, resp_body: ~s({"error":"storage_unavailable"})} = submit(@body)
    assert Repo.aggregate(WebhookEvent, :count) == 0
    refute_enqueued(worker: DeliveryWorker)
  end

  test "logs the rejection without the signature, secret, or body" do
    timestamp = System.os_time(:second)
    body = @body <> " fake-private-request-marker " <> @secret
    signature = sign(@body, timestamp)

    log =
      capture_log(fn ->
        assert %{status: 401, resp_body: ~s({"error":"invalid_signature"})} =
                 request(body, timestamp, signature)
      end)

    assert log =~ "invalid_signature"
    refute log =~ signature
    refute log =~ @secret
    refute log =~ "fake-private-request-marker"
  end

  defp submit(body, timestamp \\ System.os_time(:second)) do
    request(body, timestamp, sign(body, timestamp))
  end

  defp request(body, timestamp, signature) do
    conn(:post, "/webhooks/acme", body)
    |> maybe_header("x-acme-timestamp", timestamp && Integer.to_string(timestamp))
    |> maybe_header("x-acme-signature", signature)
    |> Router.call(Router.init([]))
  end

  defp maybe_header(conn, _name, nil), do: conn
  defp maybe_header(conn, name, value), do: put_req_header(conn, name, value)

  defp sign(body, timestamp, secret \\ @secret) do
    :crypto.mac(:hmac, :sha256, secret, [Integer.to_string(timestamp), ".", body])
    |> Base.encode16(case: :lower)
  end
end
