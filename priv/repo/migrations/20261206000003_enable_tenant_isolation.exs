defmodule SignedWebhookInbox.Repo.Migrations.EnableTenantIsolation do
  use Ecto.Migration

  def up do
    execute "ALTER TABLE webhook_inbox.webhook_events ENABLE ROW LEVEL SECURITY"

    execute """
    CREATE POLICY tenant_isolation ON webhook_inbox.webhook_events
      FOR ALL
      USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
      WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    """
  end

  def down do
    execute "DROP POLICY tenant_isolation ON webhook_inbox.webhook_events"
    execute "ALTER TABLE webhook_inbox.webhook_events DISABLE ROW LEVEL SECURITY"
  end
end
