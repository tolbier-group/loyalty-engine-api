import Config

# Configure your database. The connection is set in config/runtime.exs.
# MIX_TEST_PARTITION separates databases when tests run in partitions.
config :loyalty_engine, LoyaltyEngine.Infrastructure.Repo,
  database: "loyalty_engine_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# Tests do not start an HTTP server.
config :loyalty_engine_api, LoyaltyEngineApi.Endpoint,
  http: [ip: {127, 0, 0, 1}],
  # Local use only. Never reuse this value in production.
  secret_key_base: "pAhFsmy2VEn272ZBijQRDLvhEsS6Ig+9zEC4oFGXcxWyqCzaq+YoZjy1e+9zBhPK",
  server: false

# Tests replace each port's adapter with its Mox double, defined in the domain
# test support. A test that needs a real adapter uses
# LoyaltyEngine.PortDoubles.stub_with_adapter/1.
config :loyalty_engine, LoyaltyEngine.Health,
  database_checker: LoyaltyEngine.Health.DatabaseCheckerMock

config :loyalty_engine, LoyaltyEngine.Members,
  member_enroller: LoyaltyEngine.Members.MemberEnrollerMock,
  member_directory: LoyaltyEngine.Members.MemberDirectoryMock,
  member_catalog: LoyaltyEngine.Members.MemberCatalogMock,
  enrolment_notifier: LoyaltyEngine.Members.EnrolmentNotifierMock

config :loyalty_engine, LoyaltyEngine.Partners,
  partner_registrar: LoyaltyEngine.Partners.PartnerRegistrarMock,
  registration_notifier: LoyaltyEngine.Partners.RegistrationNotifierMock,
  partner_fetcher: LoyaltyEngine.Partners.PartnerFetcherMock,
  partner_catalog: LoyaltyEngine.Partners.PartnerCatalogMock

config :loyalty_engine, LoyaltyEngine.Ledger,
  wallet_opener: LoyaltyEngine.Ledger.WalletOpenerMock,
  wallet_directory: LoyaltyEngine.Ledger.WalletDirectoryMock,
  points_mover: LoyaltyEngine.Ledger.PointsMoverMock,
  movement_notifier: LoyaltyEngine.Ledger.MovementNotifierMock,
  member_lookup: LoyaltyEngine.Ledger.MemberLookupMock,
  transaction_history: LoyaltyEngine.Ledger.TransactionHistoryMock,
  program_creator: LoyaltyEngine.Ledger.ProgramCreatorMock,
  program_directory: LoyaltyEngine.Ledger.ProgramDirectoryMock,
  activity_summarizer: LoyaltyEngine.Ledger.ActivitySummarizerMock,
  ledger_overview: LoyaltyEngine.Ledger.LedgerOverviewMock,
  ledger_reconciler: LoyaltyEngine.Ledger.LedgerReconcilerMock

config :loyalty_engine, LoyaltyEngine.Webhooks,
  endpoint_registrar: LoyaltyEngine.Webhooks.EndpointRegistrarMock,
  event_recorder: LoyaltyEngine.Webhooks.EventRecorderMock,
  delivery_log: LoyaltyEngine.Webhooks.DeliveryLogMock,
  event_history: LoyaltyEngine.Webhooks.EventHistoryMock,
  webhook_sender: LoyaltyEngine.Webhooks.WebhookSenderMock,
  # Names resolve without the network, to fixed addresses.
  address_resolver: LoyaltyEngine.Webhooks.FakeAddressResolver,
  req_options: [plug: {Req.Test, LoyaltyEngine.Webhooks.Adapters.Req.WebhookClient}, retry: false]

# Jobs are inserted but not run; tests run them with Oban.Testing.
config :loyalty_engine, Oban, testing: :manual

config :loyalty_engine, LoyaltyEngine.Imports,
  import_recorder: LoyaltyEngine.Imports.ImportRecorderMock,
  import_history: LoyaltyEngine.Imports.ImportHistoryMock,
  row_queue: LoyaltyEngine.Imports.RowQueueMock,
  completion_notifier: LoyaltyEngine.Imports.CompletionNotifierMock,
  # A test that needs the pipeline starts it.
  start_pipeline: false

config :loyalty_engine, LoyaltyEngine.Audit,
  entry_recorder: LoyaltyEngine.Audit.EntryRecorderMock,
  entry_catalog: LoyaltyEngine.Audit.EntryCatalogMock

config :loyalty_engine, LoyaltyEngine.Identity,
  member_lookup: LoyaltyEngine.Identity.MemberLookupMock,
  member_linker: LoyaltyEngine.Identity.MemberLinkerMock,
  user_registrar: LoyaltyEngine.Identity.UserRegistrarMock,
  user_directory: LoyaltyEngine.Identity.UserDirectoryMock,
  demo_link_manager: LoyaltyEngine.Identity.DemoLinkManagerMock,
  operator_roster: LoyaltyEngine.Identity.OperatorRosterMock,
  sign_in_link_issuer: LoyaltyEngine.Identity.SignInLinkIssuerMock,
  invitation_issuer: LoyaltyEngine.Identity.InvitationIssuerMock,
  session_starter: LoyaltyEngine.Identity.SessionStarterMock,
  email_verifier: LoyaltyEngine.Identity.EmailVerifierMock,
  token_verifier: LoyaltyEngine.Identity.TokenVerifierMock,
  personal_token_manager: LoyaltyEngine.Identity.PersonalTokenManagerMock,
  api_key_manager: LoyaltyEngine.Identity.ApiKeyManagerMock,
  api_key_verifier: LoyaltyEngine.Identity.ApiKeyVerifierMock,
  sign_in_link_sender: LoyaltyEngine.Identity.SignInLinkSenderMock

config :loyalty_engine, LoyaltyEngine.Infrastructure.Mailer, adapter: Swoosh.Adapters.Test

# The tests send no email over HTTP and keep no local mailbox.
config :swoosh, api_client: false, local: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
