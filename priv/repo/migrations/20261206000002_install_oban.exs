defmodule SignedWebhookInbox.Repo.Migrations.InstallOban do
  use Ecto.Migration

  def up, do: Oban.Migrations.up(prefix: "webhook_inbox", version: 14, create_schema: false)
  def down, do: Oban.Migrations.down(prefix: "webhook_inbox", version: 1)
end
