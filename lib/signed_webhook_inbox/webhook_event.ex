defmodule SignedWebhookInbox.WebhookEvent do
  use Ecto.Schema

  @schema_prefix "webhook_inbox"
  @primary_key {:id, :binary_id, autogenerate: true}

  schema "webhook_events" do
    field(:tenant_id, :string)
    field(:provider_event_id, :string)

    field(:status, Ecto.Enum,
      values: [:pending, :delivered, :failed, :dead_lettered],
      default: :pending
    )

    field(:attempts, :integer, default: 0)
    field(:last_error, :string)
    field(:received_at, :utc_datetime_usec)
    field(:delivered_at, :utc_datetime_usec)
    field(:payload, :map)
  end
end
