defmodule SignedWebhookInbox.Repo.Migrations.CreateWebhookEvents do
  use Ecto.Migration

  def change do
    execute "CREATE SCHEMA webhook_inbox", "DROP SCHEMA webhook_inbox"

    create table(:webhook_events, prefix: "webhook_inbox", primary_key: false) do
      add :id, :uuid, primary_key: true, default: fragment("gen_random_uuid()")
      add :tenant_id, :text, null: false
      add :provider_event_id, :string, size: 128, null: false
      add :status, :text, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0
      add :last_error, :string, size: 64
      add :received_at, :utc_datetime_usec, null: false
      add :delivered_at, :utc_datetime_usec
      add :payload, :map, null: false
    end

    create unique_index(:webhook_events, [:tenant_id, :provider_event_id],
             prefix: "webhook_inbox"
           )

    create index(:webhook_events, [:tenant_id, :received_at],
             prefix: "webhook_inbox",
             where: "status IN ('pending', 'failed')",
             name: :webhook_events_pending_failed_index
           )

    create constraint(:webhook_events, :webhook_events_status_check,
             prefix: "webhook_inbox",
             check: "status IN ('pending', 'delivered', 'failed', 'dead_lettered')"
           )

    create constraint(:webhook_events, :webhook_events_attempts_check,
             prefix: "webhook_inbox",
             check: "attempts >= 0"
           )
  end
end
