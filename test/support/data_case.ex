defmodule SignedWebhookInbox.DataCase do
  @moduledoc false

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox
  alias SignedWebhookInbox.Repo

  using do
    quote do
      alias SignedWebhookInbox.{Inbox, Repo, WebhookEvent}
      use Oban.Testing, repo: Repo, prefix: "webhook_inbox"
    end
  end

  setup do
    :ok = Sandbox.checkout(Repo)
  end
end
