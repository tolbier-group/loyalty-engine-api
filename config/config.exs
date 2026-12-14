# Shared configuration of every application in the umbrella.
import Config

# Configure Mix tasks and generators
config :loyalty_engine,
  ecto_repos: [LoyaltyEngine.Infrastructure.Repo]

config :loyalty_engine_api, generators: [context_app: :loyalty_engine]

# Adapters of the domain ports.
config :loyalty_engine, LoyaltyEngine.Health,
  database_checker: LoyaltyEngine.Health.Adapters.Ecto.DatabaseProbe

# One key per port, so a port can move to another adapter here alone (D38).
config :loyalty_engine, LoyaltyEngine.Members,
  member_enroller: LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
  member_directory: LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
  member_catalog: LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
  enrolment_notifier: LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer

config :loyalty_engine, LoyaltyEngine.Partners,
  partner_registrar: LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore,
  registration_notifier: LoyaltyEngine.Bridges.PartnerWebhooks,
  partner_fetcher: LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore,
  partner_catalog: LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

config :loyalty_engine, LoyaltyEngine.Ledger,
  wallet_opener: LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore,
  wallet_directory: LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore,
  points_mover: LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore,
  movement_notifier: LoyaltyEngine.Bridges.MovementWebhooks,
  member_lookup: LoyaltyEngine.Bridges.LedgerMembers,
  transaction_history: LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore,
  program_creator: LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore,
  program_directory: LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore,
  activity_summarizer: LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore,
  ledger_overview: LoyaltyEngine.Ledger.Adapters.Ecto.OverviewStore,
  ledger_reconciler: LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore

config :loyalty_engine, LoyaltyEngine.Audit,
  entry_recorder: LoyaltyEngine.Audit.Adapters.Ecto.EntryStore,
  entry_catalog: LoyaltyEngine.Audit.Adapters.Ecto.EntryStore

config :loyalty_engine, LoyaltyEngine.Imports,
  import_recorder: LoyaltyEngine.Imports.Adapters.Ecto.ImportStore,
  import_history: LoyaltyEngine.Imports.Adapters.Ecto.ImportStore,
  row_queue: LoyaltyEngine.Imports.Adapters.Ecto.ImportStore,
  completion_notifier: LoyaltyEngine.Bridges.ImportWebhooks,
  row_arrivals: LoyaltyEngine.Imports.Adapters.Postgres.RowArrivals,
  # Whether the application starts the pipeline that applies the rows.
  start_pipeline: true

config :loyalty_engine, LoyaltyEngine.Identity,
  member_lookup: LoyaltyEngine.Bridges.MemberIdentities,
  member_linker: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  user_registrar: LoyaltyEngine.Identity.Adapters.Ecto.UserStore,
  user_directory: LoyaltyEngine.Identity.Adapters.Ecto.UserStore,
  demo_link_manager: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  operator_roster: LoyaltyEngine.Identity.Adapters.Ecto.UserStore,
  sign_in_link_issuer: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  invitation_issuer: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  session_starter: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  email_verifier: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  token_verifier: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  personal_token_manager: LoyaltyEngine.Identity.Adapters.Ecto.TokenStore,
  api_key_manager: LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore,
  api_key_verifier: LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore,
  sign_in_link_sender: LoyaltyEngine.Identity.Adapters.Swoosh.SignInMailer

config :loyalty_engine, LoyaltyEngine.Webhooks,
  endpoint_registrar: LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore,
  event_recorder: LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore,
  delivery_log: LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore,
  event_history: LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore,
  webhook_sender: LoyaltyEngine.Webhooks.Adapters.Req.WebhookClient,
  address_resolver: LoyaltyEngine.Webhooks.Adapters.Inet.AddressResolver,
  # Options of every delivery's Req request; the tests route them to a stub.
  req_options: []

# Durable jobs in PostgreSQL (D62): the webhook deliveries, in their own queue,
# with finished jobs pruned after a week. Events and attempts outlive them.
# Its tables live in the oban schema (D69).
config :loyalty_engine, Oban,
  repo: LoyaltyEngine.Infrastructure.Repo,
  prefix: "oban",
  # The queue's concurrency and the pruning are read in config/runtime.exs.
  queues: []

# The AES-256-GCM key of the webhook secrets (D62). Local use only: production
# reads its own key from WEBHOOK_ENCRYPTION_KEY in runtime.exs.
config :loyalty_engine, LoyaltyEngine.Infrastructure.EncryptedBinary,
  key: Base.decode64!("ivrUoPh0JImmDszgIvG0ebwCNIGEpSHRx4bU2/S16q0=")

# Sign-in and enrolment emails (D42, D46): the local mailbox in development, the test adapter in
# the tests, and Resend in production, configured in runtime.exs.
config :loyalty_engine, LoyaltyEngine.Infrastructure.Mailer, adapter: Swoosh.Adapters.Local

config :swoosh, api_client: Swoosh.ApiClient.Req

# Configures the endpoint
config :loyalty_engine_api, LoyaltyEngineApi.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [
      json: LoyaltyEngineApi.JsonApi.ErrorJSON,
      jsonapi: LoyaltyEngineApi.JsonApi.ErrorJSON
    ]
  ],
  pubsub_server: LoyaltyEngine.PubSub

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Replace the value of every parameter whose name holds one of these words in
# the logs (step 11.21): passwords, sign-in and verification tokens, and
# secrets and keys, in snake case and in the camel case of JSON:API's members.
# The match is case sensitive. Phoenix's default filters only "password".
config :phoenix, :filter_parameters, ~w(password Password token Token secret Secret key Key)

# JSON:API media type. Changing MIME types requires `mix deps.compile mime --force`.
config :mime, :types, %{"application/vnd.api+json" => ["jsonapi"]}
config :phoenix_template, :format_encoders, jsonapi: Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
