defmodule SignedWebhookInbox.Application do
  @moduledoc false

  use Application

  alias SignedWebhookInbox.{Repo, Router}

  @impl true
  def start(_type, _args) do
    children = [Repo, {Oban, Application.fetch_env!(:signed_webhook_inbox, Oban)}]

    children =
      case Application.get_env(:signed_webhook_inbox, :http_port) do
        nil ->
          children

        port ->
          http_options = [log_protocol_errors: false, log_exceptions_with_status_codes: []]
          ip = Application.fetch_env!(:signed_webhook_inbox, :http_ip)
          children ++ [{Bandit, plug: Router, ip: ip, port: port, http_options: http_options}]
      end

    Supervisor.start_link(children, strategy: :one_for_one)
  end
end
