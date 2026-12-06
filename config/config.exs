import Config

config :signed_webhook_inbox, ecto_repos: [SignedWebhookInbox.Repo]

config :signed_webhook_inbox, SignedWebhookInbox.Repo,
  log: false,
  migration_default_prefix: "public"

config :signed_webhook_inbox, Oban,
  repo: SignedWebhookInbox.Repo,
  prefix: "webhook_inbox",
  queues: [fulfilment: 5]

config :logger, :default_formatter, metadata: [:event_id, :attempt]

if config_env() == :test do
  config :signed_webhook_inbox, SignedWebhookInbox.Repo,
    username: "inbox",
    password: "fake-local-postgres-password",
    hostname: "127.0.0.1",
    port: 5442,
    database: "webhook_inbox_test",
    pool: Ecto.Adapters.SQL.Sandbox

  config :signed_webhook_inbox, Oban, testing: :manual

  config :signed_webhook_inbox,
    webhook_secret: "fake-acme-shared-secret",
    tenant_id: "demo",
    downstream_url: "https://fulfilment.example.invalid/orders",
    downstream_token: "fake-fulfilment-token",
    downstream_adapter: [plug: {Req.Test, SignedWebhookInbox.Fulfilment}]
end
