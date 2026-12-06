defmodule SignedWebhookInbox.DeliveryWorker do
  @moduledoc false

  use Oban.Worker, queue: :fulfilment, max_attempts: 5

  import Ecto.Changeset, only: [change: 2]
  require Logger

  alias Oban.{Job, PerformError, Worker}
  alias SignedWebhookInbox.{Fulfilment, Repo, WebhookEvent}

  @impl Worker
  def perform(%Job{args: %{"event_id" => id}} = job) do
    case Repo.get(WebhookEvent, id) do
      %WebhookEvent{status: :pending} = event ->
        record(event, job, Fulfilment.send_order(event))

      %WebhookEvent{} ->
        :ok

      nil ->
        {:cancel, "event_missing"}
    end
  rescue
    _error in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.error("Could not store fulfilment outcome", event_id: id, attempt: job.attempt)
      {:error, "storage_unavailable"}
  end

  @impl Worker
  def backoff(%Job{unsaved_error: %{reason: %PerformError{reason: {:error, {_, delay}}}}})
      when is_integer(delay),
      do: delay

  def backoff(%Job{} = job), do: Worker.backoff(job)

  defp record(event, job, :ok) do
    event
    |> change(
      status: :delivered,
      attempts: job.attempt,
      last_error: nil,
      delivered_at: DateTime.utc_now()
    )
    |> Repo.update!()

    :ok
  end

  defp record(event, job, {:fail, reason}) do
    record_failure(event, job, :failed, reason)
    {:cancel, reason}
  end

  defp record(event, job, {:retry, reason, delay}) do
    status = if job.attempt >= job.max_attempts, do: :dead_lettered, else: :pending
    record_failure(event, job, status, reason)
    {:error, {reason, delay}}
  end

  defp record_failure(event, job, status, reason) do
    event
    |> change(status: status, attempts: job.attempt, last_error: reason)
    |> Repo.update!()

    Logger.warning("Fulfilment attempt ended as #{status}: #{reason}",
      event_id: event.id,
      attempt: job.attempt
    )
  end
end
