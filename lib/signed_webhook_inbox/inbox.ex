defmodule SignedWebhookInbox.Inbox do
  @moduledoc false

  alias SignedWebhookInbox.{DeliveryWorker, Repo, WebhookEvent}

  def accept(tenant, provider_event_id, payload) do
    event = %{
      tenant_id: tenant,
      provider_event_id: provider_event_id,
      payload: payload,
      received_at: DateTime.utc_now()
    }

    Repo.transact(fn ->
      case insert_event(event) do
        {0, []} -> {:ok, :duplicate}
        {1, [%WebhookEvent{id: id}]} -> enqueue(id)
      end
    end)
  rescue
    error in Postgrex.Error ->
      case error.postgres do
        %{code: :untranslatable_character} -> {:error, :invalid_payload}
        _ -> {:error, :storage_unavailable}
      end

    _error in [DBConnection.ConnectionError, Ecto.ConstraintError] ->
      {:error, :storage_unavailable}
  end

  defp insert_event(event) do
    Repo.insert_all(WebhookEvent, [event],
      conflict_target: [:tenant_id, :provider_event_id],
      on_conflict: :nothing,
      returning: [:id]
    )
  end

  defp enqueue(id) do
    case Oban.insert(DeliveryWorker.new(%{event_id: id})) do
      {:ok, _job} -> {:ok, :accepted}
      {:error, _reason} -> {:error, :storage_unavailable}
    end
  end
end
