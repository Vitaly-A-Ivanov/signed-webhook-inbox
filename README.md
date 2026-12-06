# Signed Webhook Inbox

Acme Shop sends order events to a Plug handler. The handler checks the signature and saves the
event and an Oban job in one PostgreSQL transaction. The job forwards the order to a fulfilment
API. The inbox records the outcome and keeps failed deliveries available for inspection.

```mermaid
sequenceDiagram
    participant A as Acme Shop
    participant I as Inbox
    participant P as PostgreSQL
    participant W as Oban worker
    participant F as Fulfilment API
    A->>I: POST signed order event
    I->>I: Verify HMAC over timestamp and raw body, then decode JSON
    I->>P: In one transaction, insert event and job if new
    P-->>I: Commit
    I-->>A: 200 accepted or duplicate
    P->>W: Run delivery job
    W->>F: POST order with Idempotency-Key
    F-->>W: Response or transport error
    W->>P: Record outcome and schedule retry if needed
```

## Webhook contract

Send a JSON body to `POST /webhooks/acme`. An event looks like this.

```json
{"event_id":"evt-1","type":"order.created","order_id":"order-1"}
```

- `X-Acme-Timestamp` is the Unix timestamp in seconds. The inbox accepts timestamps within five
  minutes of its clock in either direction.
- `X-Acme-Signature` is the hex HMAC-SHA256 of the ASCII timestamp, a literal dot, and the exact
  bytes sent as the request body. Use the configured Acme signing secret as the HMAC key.
- Send one of each signing header. Event and order IDs are 1–128 characters using letters,
  digits, and `_ . : -`. The body limit is 64 KiB. Extra JSON fields are saved and forwarded.
- The signing secret belongs to the configured tenant. A tenant field in the body does not
  select which tenant owns the row.

## Error handling

| Case | Webhook response or job outcome |
| --- | --- |
| First valid delivery | `200 {"status":"accepted"}` after the event and job commit |
| Valid duplicate for the same tenant and provider event ID | `200 {"status":"duplicate"}`. The original event and job stay as they were. |
| Missing, incorrect, or stale signature | `401 invalid_signature` |
| Invalid JSON or order fields | `422 invalid_payload` |
| Body over 64 KiB | `413 body_too_large` |
| Body could not be read or timed out | `400` or `408` |
| Database write or enqueue fails | `503 storage_unavailable`. Acme can retry. |
| Fulfilment returns 2xx | Mark `delivered` and record the time. |
| Fulfilment returns 4xx other than 408/429, or an unexpected status such as 3xx | Mark `failed` with the status code and cancel the job. |
| Fulfilment returns 408, 429, or 5xx, or the connection fails or times out | Keep the event `pending`. Oban retries with jittered backoff. A valid `Retry-After` in seconds or HTTP-date form sets the delay, up to 24 hours. |
| Fifth attempt still fails with a retryable error | Mark `dead_lettered`. Oban discards the exhausted job. |

The webhook handler returns errors in the shape `{"error":"invalid_signature"}`. In particular, a webhook
`200` confirms that PostgreSQL committed the event and job. Delivery happens separately.

## Run locally

Install the Erlang and Elixir versions in `.tool-versions` and start Docker. The database listens
on `127.0.0.1:5442`. Load the placeholder values from `.env.example` for a local run.

```sh
mix local.hex --force
mix local.rebar --force
mix deps.get
docker compose up -d --wait
set -a
. ./.env.example
set +a
mix ecto.migrate
mix run --no-halt
```

In development Bandit listens on loopback. The default webhook URL is `http://127.0.0.1:4088/webhooks/acme`. To see a successful delivery
outside the tests, run a local fulfilment stub that accepts `POST /orders` on port 4089 and returns
a 2xx, or point `FULFILMENT_URL` at an endpoint you control. In a second shell with the same sample
settings, send a signed event.

```sh
body='{"event_id":"evt-1","type":"order.created","order_id":"order-1"}'
timestamp=$(date +%s)
signature=$(elixir -e '
  [timestamp, body] = System.argv()
  key = System.fetch_env!("ACME_WEBHOOK_SECRET")
  IO.write(Base.encode16(:crypto.mac(:hmac, :sha256, key, [timestamp, ".", body]), case: :lower))
' -- "$timestamp" "$body")
curl -sS http://127.0.0.1:4088/webhooks/acme \
  -H 'Content-Type: application/json' \
  -H "X-Acme-Timestamp: $timestamp" \
  -H "X-Acme-Signature: $signature" \
  --data-binary "$body"
```

## Test

With dependencies installed and PostgreSQL running, `mix test` creates and migrates a separate
`webhook_inbox_test` database. The tests use Ecto's SQL sandbox, Oban's manual mode, and
`Req.Test` for the fulfilment API. The tenant policy test creates a restricted role inside a
rolled-back transaction, so use the local Docker database or an equivalent disposable database
with a role that can create roles and databases.

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix credo --strict
mix test
```

## Secrets

Set `DATABASE_URL`, `ACME_WEBHOOK_SECRET`, `FULFILMENT_URL` and `FULFILMENT_API_TOKEN` in the
process environment. `config/runtime.exs` fails at startup if any are missing or blank. It reads
the process environment directly. `.env.example` contains local placeholders, and Git ignores
`.env` and other `.env.*` files. For a hosted database use TLS with `?ssl=true` in the URL.
Production configuration requires HTTPS for fulfilment. Terminate HTTPS for incoming webhooks
at the ingress proxy.

Application logs use fixed reason codes, the internal event UUID, and attempt numbers. They omit
request headers, bodies, database error details, and downstream response details. SQL query logging
and Bandit's raw exception logging are disabled. Keep the same rules in any proxy or telemetry
handlers you add.

## PostgreSQL and Supabase

- [The table migration](priv/repo/migrations/20261206000001_create_webhook_events.exs) uses column
  constraints and a unique index on `(tenant_id, provider_event_id)`. The application uses
  `INSERT ... ON CONFLICT DO NOTHING RETURNING id` so concurrent deliveries compete for one row.
  The partial index on `(tenant_id, received_at)` supports looking up a tenant's pending and
  failed rows in receive order. Oban uses its own indexes for job polling.
- [The RLS migration](priv/repo/migrations/20261206000003_enable_tenant_isolation.exs) applies
  tenant checks to reads and writes by restricted roles. A role with suitable table grants sees
  no rows without a tenant setting. Set it from trusted identity inside the same transaction
  with `SELECT set_config('app.tenant_id', $1, true)`. A client with a direct SQL login can set
  its own custom setting, so this policy assumes trusted code controls that connection.
- Keep the `webhook_inbox` schema out of Supabase's exposed schemas. Use a server-side PostgreSQL
  connection. The sample runs migrations and the app with the same trusted database role.
  The table owner bypasses RLS, as do superusers and roles with `BYPASSRLS`. The inbox and worker
  can therefore read across tenants. Supabase JWTs do not populate `app.tenant_id` on
  their own. Tenant-facing access would need a restricted role and trusted tenant context, or a
  separate policy based on the caller's JWT. [PostgreSQL row security](https://www.postgresql.org/docs/16/ddl-rowsecurity.html) · [Supabase API security](https://supabase.com/docs/guides/api/securing-your-api)

## Design decisions

- One deployment has one Acme signing secret, one tenant, and one fulfilment destination.
  Workers use that destination for every job on their queue. Deployments with different
  fulfilment credentials need separate queues or tenant-aware credential lookup.
- The five-minute timestamp window limits how long a captured signature is useful. The unique
  index handles repeats within that window and later signed retries while the event row exists.
  If Acme needs to retry an old delivery, it must sign it with a fresh timestamp.
- Delivery is at least once. A crash after fulfilment accepts a request can lead to another
  attempt. Every attempt for the row sends the same UUID as `Idempotency-Key`. The downstream
  service needs to honour that key to prevent duplicate fulfilment. The database transaction
  stays short because it finishes before any downstream call.
- Req makes one request per Oban attempt and does not follow redirects. The worker uses status
  and headers only, so it stops reading a downstream body at its first chunk.
- Dead-lettered events stay in the inbox. The sample has no replay UI or automatic retention.
  A hard worker crash or an unavailable database on the final attempt can leave an event pending.
  Operate the queue and inbox together when investigating long-pending rows. Set a payload
  retention policy before using the sample with real orders.
