import Config

# Runs in every environment, including releases, after compilation and before
# the system starts. Compile-time configuration does not belong here. A release
# ships only this file, so it cannot import others.
#
# Sections: helpers, then one per area: server and network, database, shared
# infrastructure, Identity, Imports, and Webhooks. Each module is configured in
# one block, with what production alone requires inside its own section.

# --- Helpers -----------------------------------------------------------------

# Tests use fixed values for the settings that do not reach the database,
# whatever the shell defines, so a developer's .envrc cannot change their
# results (D9). Elsewhere `read` reads the environment.
fixed_in_test = fn value_for_tests, read ->
  if config_env() == :test, do: value_for_tests, else: read.()
end

# Reads a required variable; unset or empty stops startup with an example.
read_required = fn variable, example ->
  case System.get_env(variable) do
    value when value not in [nil, ""] -> value
    _missing -> raise "environment variable #{variable} is missing, such as #{example}"
  end
end

# Reads a whole integer from an environment variable, using the default only
# when the variable is unset. The error names the variable and what it expects,
# and never includes the value.
read_integer = fn variable, default, valid?, expected ->
  with {value, ""} <- Integer.parse(System.get_env(variable, default)),
       true <- valid?.(value) do
    value
  else
    _invalid -> raise "environment variable #{variable} must be #{expected}"
  end
end

read_positive = fn variable, default ->
  read_integer.(variable, default, &(&1 > 0), "a positive integer")
end

read_port = fn variable, default ->
  read_integer.(variable, default, &(&1 in 1..65_535), "an integer between 1 and 65535")
end

# A setting that only tunes behavior (D70, docs/CONFIGURATION.md): a positive
# integer, in the unit its variable names. Tests use the default.
read_tuning = fn variable, default ->
  fixed_in_test.(String.to_integer(default), fn -> read_positive.(variable, default) end)
end

# An allowed CORS origin is exact: http or https, a host, and an optional port,
# without a path. Wildcards are not allowed.
valid_origin? = fn origin ->
  case URI.parse(origin) do
    %URI{scheme: scheme, host: host, port: port, path: nil, query: nil, fragment: nil}
    when scheme in ["http", "https"] and is_binary(host) and host != "" and port in 1..65_535 ->
      true

    _invalid ->
      false
  end
end

# Reads a comma-separated list of CORS origins, using the default only when the
# variable is unset. An empty value allows no origin.
read_origins = fn variable, default ->
  origins =
    case System.get_env(variable, default) do
      "" -> []
      value -> value |> String.split(",") |> Enum.map(&String.trim/1)
    end

  if Enum.all?(origins, valid_origin?) do
    origins
  else
    raise "environment variable #{variable} must be a comma-separated list of origins " <>
            "such as https://app.example.com, without paths or wildcards"
  end
end

# Reads an HTTP header name, lowercased, or nil when empty.
read_header = fn variable, default ->
  case System.get_env(variable, default) do
    "" ->
      nil

    header ->
      if header =~ ~r/\A[!#$%&'*+.^_`|~0-9A-Za-z-]+\z/,
        do: String.downcase(header),
        else: raise("environment variable #{variable} must be a header name or empty")
  end
end

minute_s = 60
hour_s = 60 * minute_s
day_s = 24 * hour_s

# --- Server and network ------------------------------------------------------

port = read_port.("PORT", "4000")

# In production the public host behind the platform's HTTPS proxy, used in
# generated URLs, and a release starts the server itself on every IPv4 and
# IPv6 interface.
production_endpoint = fn ->
  [
    url: [host: System.get_env("PHX_HOST", "example.com"), port: 443, scheme: "https"],
    http: [port: port, ip: {0, 0, 0, 0, 0, 0, 0, 0}],
    server: true,
    secret_key_base: read_required.("SECRET_KEY_BASE", "the output of mix phx.gen.secret")
  ]
end

config :loyalty_engine_api,
       LoyaltyEngineApi.Endpoint,
       if(config_env() == :prod, do: production_endpoint.(), else: [http: [port: port]])

config :loyalty_engine_api, LoyaltyEngineApi.Cors,
  allowed_origins:
    fixed_in_test.(["https://client.test"], fn ->
      read_origins.("CORS_ALLOWED_ORIGINS", "")
    end)

# The header with the client's address behind a proxy, which the rate limits
# and the API keys' address ranges read: Fly.io's in production, and the
# peer's address when empty, as in development. Tests set it themselves.
config :loyalty_engine_api,
  client_ip_header:
    fixed_in_test.(nil, fn ->
      read_header.("CLIENT_IP_HEADER", if(config_env() == :prod, do: "fly-client-ip", else: ""))
    end)

# The limits of the requests for links, per client address and per email, in a
# window of milliseconds (D42).
config :loyalty_engine_api, LoyaltyEngineApi.Sessions.Throttle,
  window_ms: read_tuning.("SIGN_IN_RATE_WINDOW_MINUTES", "60") * minute_s * 1_000,
  per_address: read_tuning.("SIGN_IN_RATE_PER_ADDRESS", "20"),
  per_email: read_tuning.("SIGN_IN_RATE_PER_EMAIL", "5")

# --- Database ----------------------------------------------------------------

# Development and tests connect to the local database; bin/requests runs the
# development server against a throwaway one (D41). Production connects to
# DATABASE_URL with TLS, verifying the server certificate and host. Query
# parameters of the URL, such as Neon's sslmode, are dropped because Ecto would
# pass them to Postgrex as options it does not accept.
local_database = fn ->
  [
    hostname: System.get_env("PGHOST", "localhost"),
    port: read_port.("PGPORT", "5432"),
    username: System.get_env("PGUSER", "postgres"),
    password: System.get_env("PGPASSWORD", "postgres")
  ]
end

repo =
  case config_env() do
    :test ->
      local_database.()

    :dev ->
      local_database.() ++ [database: System.get_env("DEV_DATABASE", "loyalty_engine_dev")]

    :prod ->
      database_url = read_required.("DATABASE_URL", "ecto://USER:PASS@HOST/DATABASE")

      [
        url: database_url |> URI.parse() |> Map.put(:query, nil) |> URI.to_string(),
        ssl: true,
        pool_size: read_positive.("POOL_SIZE", "10"),
        socket_options: if(System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: [])
      ]
  end

config :loyalty_engine, LoyaltyEngine.Infrastructure.Repo, repo

# --- Shared infrastructure ---------------------------------------------------

config :loyalty_engine, LoyaltyEngine.Health,
  readiness_time_limit_ms:
    fixed_in_test.(2_000, fn -> read_positive.("HEALTH_CHECK_TIMEOUT_MS", "2000") end)

# Page sizes of every paginated collection (D18). The default size cannot exceed
# the maximum.
{page_default_size, page_max_size} =
  fixed_in_test.({20, 100}, fn ->
    max_size = read_positive.("PAGE_MAX_SIZE", "100")

    default_size =
      read_integer.(
        "PAGE_DEFAULT_SIZE",
        "20",
        &(&1 in 1..max_size),
        "an integer between 1 and PAGE_MAX_SIZE"
      )

    {default_size, max_size}
  end)

config :loyalty_engine, LoyaltyEngine.Infrastructure.Page,
  default_size: page_default_size,
  max_size: page_max_size

# The address that sends the emails. In production Resend sends them; its key
# is a Fly.io secret.
config :loyalty_engine, LoyaltyEngine.Infrastructure,
  mail_from:
    fixed_in_test.("sign-in@mail.test", fn -> System.get_env("MAIL_FROM", "sign-in@localhost") end)

if config_env() == :prod do
  config :loyalty_engine, LoyaltyEngine.Infrastructure.Mailer,
    adapter: Swoosh.Adapters.Resend,
    api_key: read_required.("RESEND_API_KEY", "the key of a Resend account")

  config :swoosh, local: false
end

# --- Identity ----------------------------------------------------------------

# The page of the web client that signs in with the token of an emailed link,
# which follows it in the fragment (D42). The page that verifies another email
# of a member is its sibling (D67).
sign_in_url =
  case config_env() do
    :test -> "https://app.test/sign-in"
    :dev -> System.get_env("SIGN_IN_URL", "http://localhost:5173/sign-in")
    :prod -> read_required.("SIGN_IN_URL", "https://app.example.com/sign-in")
  end

# How long each sign-in credential works (D42, D51, D67), in seconds, the
# longest a personal token may ask for, in days (step 11.4), and
# whether the operators' permanent demo links sign in (D65): off unless
# DEMO_LINKS_ENABLED is true, and on in tests.
config :loyalty_engine, LoyaltyEngine.Identity,
  sign_in_url: sign_in_url,
  email_verification_url:
    if(sign_in_url == "", do: "", else: sign_in_url |> URI.merge("verify-email") |> to_string()),
  sign_in_link_validity_s: read_tuning.("SIGN_IN_LINK_VALIDITY_MINUTES", "15") * minute_s,
  invitation_validity_s: read_tuning.("INVITATION_VALIDITY_DAYS", "7") * day_s,
  session_validity_s: read_tuning.("SESSION_VALIDITY_DAYS", "60") * day_s,
  personal_token_validity_s: read_tuning.("PERSONAL_TOKEN_VALIDITY_HOURS", "24") * hour_s,
  personal_token_max_validity_days: read_tuning.("PERSONAL_TOKEN_MAX_VALIDITY_DAYS", "30"),
  email_verification_validity_s:
    read_tuning.("EMAIL_VERIFICATION_VALIDITY_MINUTES", "15") * minute_s,
  demo_links_enabled:
    fixed_in_test.(true, fn -> System.get_env("DEMO_LINKS_ENABLED", "false") in ~w(true 1) end)

# --- Imports -----------------------------------------------------------------

# The limits of an uploaded file, and the pipeline's concurrency, batches, and
# fallback poll (D68). The processors share the database pool with the
# requests. A stored import wakes the pipeline at once; the poll only covers a
# lost notification or an unavailable database.
config :loyalty_engine, LoyaltyEngine.Imports,
  max_bytes: read_tuning.("IMPORT_MAX_BYTES", "10000000"),
  max_lines: read_tuning.("IMPORT_MAX_LINES", "50000"),
  processors: read_tuning.("IMPORT_PROCESSORS", "4"),
  batch_size: read_tuning.("IMPORT_BATCH_SIZE", "100"),
  poll_interval_ms: read_tuning.("IMPORT_POLL_INTERVAL_SECONDS", "30") * 1_000

# --- Webhooks ----------------------------------------------------------------

# The demo receiver (D62), every partner's endpoint until it sets its own: the
# public host in production, and the local server elsewhere, whose plain http
# only development and tests accept.
demo_receiver_base =
  if config_env() == :prod,
    do: "https://" <> System.get_env("PHX_HOST", "example.com"),
    else: "http://localhost:#{port}"

config :loyalty_engine, LoyaltyEngine.Webhooks,
  demo_receiver_url: demo_receiver_base <> "/api/demo/webhook-receiver/{partner_id}",
  allow_local_http: config_env() != :prod

# The concurrent webhook deliveries, and how long finished delivery jobs stay
# (D62). Events and attempts outlive them.
config :loyalty_engine, Oban,
  queues: [webhooks: read_tuning.("WEBHOOK_CONCURRENCY", "10")],
  plugins: [
    {Oban.Plugins.Pruner, max_age: read_tuning.("WEBHOOK_JOB_RETENTION_DAYS", "7") * day_s}
  ]

# The key that encrypts the partners' webhook secrets (D62), a Fly.io secret:
# 32 random bytes in Base64, such as `openssl rand -base64 32` prints.
# Development and tests use the fixed key of config/config.exs.
if config_env() == :prod do
  webhook_encryption_key =
    with value when is_binary(value) <- System.get_env("WEBHOOK_ENCRYPTION_KEY"),
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(value) do
      key
    else
      _missing_or_invalid ->
        raise "environment variable WEBHOOK_ENCRYPTION_KEY must hold 32 bytes in Base64"
    end

  config :loyalty_engine, LoyaltyEngine.Infrastructure.EncryptedBinary,
    key: webhook_encryption_key
end
