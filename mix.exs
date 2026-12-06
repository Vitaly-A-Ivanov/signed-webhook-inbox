defmodule SignedWebhookInbox.MixProject do
  use Mix.Project

  def project do
    [
      app: :signed_webhook_inbox,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]],
      deps: deps()
    ]
  end

  def application do
    [
      mod: {SignedWebhookInbox.Application, []},
      extra_applications: [:logger, :crypto]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:bandit, "~> 1.10"},
      {:ecto_sql, "~> 3.13"},
      {:jason, "~> 1.4"},
      {:oban, "~> 2.20"},
      {:plug, "~> 1.19"},
      {:postgrex, "~> 0.21"},
      {:req, "~> 0.7.5"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end
end
