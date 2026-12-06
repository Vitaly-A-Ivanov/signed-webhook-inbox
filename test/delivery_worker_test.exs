defmodule SignedWebhookInbox.DeliveryWorkerTest do
  use SignedWebhookInbox.DataCase

  import ExUnit.CaptureLog
  import Plug.Conn

  alias SignedWebhookInbox.{DeliveryWorker, Fulfilment}

  setup do
    payload = %{"event_id" => "evt-2", "type" => "order.created", "order_id" => "order-2"}
    assert {:ok, :accepted} = Inbox.accept("demo", "evt-2", payload)
    assert [%WebhookEvent{} = event] = Repo.all(WebhookEvent)
    %{event: event}
  end

  test "marks a 2xx delivered and skips further work for that row", %{event: event} do
    Req.Test.expect(Fulfilment, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/orders"
      assert get_req_header(conn, "authorization") == ["Bearer fake-fulfilment-token"]
      assert get_req_header(conn, "idempotency-key") == [event.id]
      assert {:ok, body, conn} = read_body(conn)
      assert Jason.decode!(body) == event.payload
      send_resp(conn, 204, "")
    end)

    assert :ok = deliver(event)

    assert %WebhookEvent{
             status: :delivered,
             attempts: 1,
             delivered_at: %DateTime{},
             last_error: nil
           } =
             Repo.reload!(event)

    assert :ok = deliver(event, attempt: 2)
    assert Repo.reload!(event).attempts == 1
  end

  test "cancels on a permanent 4xx and omits downstream response details from logs", %{
    event: event
  } do
    Req.Test.expect(Fulfilment, fn conn ->
      [authorization] = get_req_header(conn, "authorization")
      send_resp(conn, 422, "fake-private-response-marker " <> authorization)
    end)

    log =
      capture_log(fn ->
        assert {:cancel, "http_422"} = deliver(event)
      end)

    assert log =~ "failed"
    refute log =~ "fake-private-response-marker"
    refute log =~ "fake-fulfilment-token"

    assert %WebhookEvent{status: :failed, attempts: 1, last_error: "http_422", delivered_at: nil} =
             Repo.reload!(event)
  end

  for status <- [408, 503] do
    test "retries HTTP #{status}", %{event: event} do
      status = unquote(status)
      reason = "http_#{status}"
      Req.Test.expect(Fulfilment, &send_resp(&1, status, ""))

      assert {:error, {^reason, nil}} = deliver(event)

      assert %WebhookEvent{status: :pending, attempts: 1, last_error: ^reason} =
               Repo.reload!(event)
    end
  end

  for {transport, expected} <- [timeout: "timeout", econnrefused: "transport_error"] do
    test "retries a #{transport} transport error", %{event: event} do
      transport = unquote(transport)
      expected = unquote(expected)
      Req.Test.expect(Fulfilment, &Req.Test.transport_error(&1, transport))

      assert {:error, {^expected, nil}} = deliver(event)

      assert %WebhookEvent{status: :pending, attempts: 1, last_error: ^expected} =
               Repo.reload!(event)
    end
  end

  test "uses Retry-After on a 429 and keeps the key stable across attempts", %{event: event} do
    Req.Test.expect(Fulfilment, fn conn ->
      assert get_req_header(conn, "idempotency-key") == [event.id]

      conn
      |> put_resp_header("retry-after", "120")
      |> send_resp(429, "")
    end)

    Req.Test.expect(Fulfilment, fn conn ->
      assert get_req_header(conn, "idempotency-key") == [event.id]
      send_resp(conn, 200, "")
    end)

    before = DateTime.utc_now()
    assert %{failure: 1} = Oban.drain_queue(queue: :fulfilment, with_safety: false)

    assert %WebhookEvent{status: :pending, attempts: 1, last_error: "http_429"} =
             Repo.reload!(event)

    assert %Oban.Job{state: "retryable", scheduled_at: scheduled_at} = queued_job()
    assert DateTime.diff(scheduled_at, before) >= 120
    assert DateTime.diff(scheduled_at, DateTime.utc_now()) <= 120

    assert %{success: 1} =
             Oban.drain_queue(queue: :fulfilment, with_scheduled: true, with_safety: false)

    assert %WebhookEvent{status: :delivered, attempts: 2, last_error: nil} = Repo.reload!(event)
  end

  test "falls back to Oban backoff for a malformed Retry-After", %{event: event} do
    Req.Test.expect(Fulfilment, fn conn ->
      conn
      |> put_resp_header("retry-after", "120junk")
      |> send_resp(429, "")
    end)

    assert {:error, {"http_429", nil}} = deliver(event)
  end

  test "dead-letters a transient failure after five attempts", %{event: event} do
    Req.Test.expect(Fulfilment, 5, &send_resp(&1, 503, ""))

    assert %{failure: 4, discard: 1} =
             Oban.drain_queue(
               queue: :fulfilment,
               with_scheduled: true,
               with_recursion: true,
               with_safety: false
             )

    assert %Oban.Job{state: "discarded", attempt: 5} = queued_job()

    assert %WebhookEvent{status: :dead_lettered, attempts: 5, last_error: "http_503"} =
             Repo.reload!(event)
  end

  defp queued_job do
    Repo.one!(Oban.Job, prefix: "webhook_inbox")
  end

  defp deliver(event, opts \\ []) do
    perform_job(DeliveryWorker, %{event_id: event.id}, opts)
  end
end
