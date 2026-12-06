defmodule SignedWebhookInbox.Repo do
  use Ecto.Repo, otp_app: :signed_webhook_inbox, adapter: Ecto.Adapters.Postgres
end
