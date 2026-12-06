import Config

if config_env() != :test do
  required = fn name ->
    case System.get_env(name) do
      nil ->
        raise "Missing required environment variable #{name}"

      value ->
        if String.trim(value) == "", do: raise("Missing required environment variable #{name}")
        value
    end
  end

  database_url = required.("DATABASE_URL")
  webhook_secret = required.("ACME_WEBHOOK_SECRET")
  downstream_token = required.("FULFILMENT_API_TOKEN")
  downstream_url = required.("FULFILMENT_URL")

  case URI.new(database_url) do
    {:ok, %URI{scheme: scheme, host: host, path: "/" <> database, query: query, fragment: nil}}
    when scheme in ["ecto", "postgres", "postgresql"] and is_binary(host) and host != "" and
           database != "" and query in [nil, "ssl=true", "ssl=false"] ->
      if String.contains?(database, "/"), do: raise("DATABASE_URL must name one database")

    _ ->
      raise "DATABASE_URL must be a PostgreSQL URL with a host and database (optional ?ssl=true or ?ssl=false)"
  end

  allowed_schemes = if config_env() == :prod, do: ["https"], else: ["http", "https"]

  with {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil}} <-
         URI.new(downstream_url),
       true <- scheme in allowed_schemes and is_binary(host) and host != "" do
    :ok
  else
    _ ->
      raise "FULFILMENT_URL must be an absolute HTTP(S) URL without credentials or a fragment (HTTPS in prod)"
  end

  port =
    case Integer.parse(System.get_env("PORT", "4088")) do
      {port, ""} when port in 1..65_535 -> port
      _ -> raise "PORT must be an integer between 1 and 65535"
    end

  tenant = System.get_env("ACME_TENANT_ID", "demo")

  unless Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,128}\z/, tenant) do
    raise "ACME_TENANT_ID must be a non-empty identifier of at most 128 characters"
  end

  config :signed_webhook_inbox, SignedWebhookInbox.Repo, url: database_url

  config :signed_webhook_inbox,
    webhook_secret: webhook_secret,
    tenant_id: tenant,
    downstream_url: downstream_url,
    downstream_token: downstream_token,
    http_ip: if(config_env() == :prod, do: {0, 0, 0, 0}, else: {127, 0, 0, 1}),
    http_port: port
end
