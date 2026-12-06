defmodule SignedWebhookInbox.TenantPolicyTest do
  use SignedWebhookInbox.DataCase

  test "scopes tenant reads and writes for a non-owner role" do
    assert {:ok, :accepted} = Inbox.accept("tenant-a", "same-id", %{})
    assert {:ok, :accepted} = Inbox.accept("tenant-b", "same-id", %{})

    Repo.query!("CREATE ROLE inbox_test_reader NOLOGIN NOBYPASSRLS")
    Repo.query!("GRANT USAGE ON SCHEMA webhook_inbox TO inbox_test_reader")
    Repo.query!("GRANT SELECT, INSERT ON webhook_inbox.webhook_events TO inbox_test_reader")
    Repo.query!("SET LOCAL ROLE inbox_test_reader")

    assert Repo.all(WebhookEvent) == []
    Repo.query!("SELECT set_config('app.tenant_id', $1, true)", ["tenant-a"])
    assert [%WebhookEvent{tenant_id: "tenant-a"}] = Repo.all(WebhookEvent)

    assert_raise Postgrex.Error, ~r/row-level security/, fn ->
      Repo.insert!(%WebhookEvent{
        tenant_id: "tenant-b",
        provider_event_id: "forbidden",
        payload: %{},
        received_at: DateTime.utc_now()
      })
    end
  end
end
