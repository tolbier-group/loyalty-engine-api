defmodule LoyaltyEngineApi.Router do
  use LoyaltyEngineApi, :router

  pipeline :api do
    plug :accepts, ["json", "jsonapi"]
    plug OpenApiSpex.Plug.PutApiSpec, module: LoyaltyEngineApi.ApiSpec
  end

  pipeline :authenticated do
    plug LoyaltyEngineApi.Auth
  end

  # Partner users and API keys act for their partner, and operators for the one
  # of X-Partner-Id (D52, D72).
  pipeline :partner_scoped do
    plug LoyaltyEngineApi.Auth, api_keys: true
    plug LoyaltyEngineApi.PartnerScope
  end

  # A partner's own users, and operators, manage its API keys (D47, D52) and
  # its webhook endpoint (D62).
  pipeline :partner_users_scoped do
    plug LoyaltyEngineApi.Auth
    plug LoyaltyEngineApi.PartnerScope
  end

  # Any caller, an API key included, without a partner: the API's limits in
  # force describe the platform (D71).
  pipeline :any_caller do
    plug LoyaltyEngineApi.Auth, api_keys: true
  end

  # The partner's document is the public one (D63).
  pipeline :partner_api_spec do
    plug OpenApiSpex.Plug.PutApiSpec, module: LoyaltyEngineApi.PartnerApiSpec
  end

  scope "/api" do
    pipe_through [:api, :partner_api_spec]

    get "/openapi", OpenApiSpex.Plug.RenderSpec, []
  end

  scope "/api", LoyaltyEngineApi do
    get "/docs", ApiDocs.Controller, :show
  end

  # Unversioned, where the platform probes it (D42).
  scope "/api", LoyaltyEngineApi do
    pipe_through :api

    get "/health", Health.Controller, :show
  end

  scope "/api/v1", LoyaltyEngineApi do
    pipe_through [:api, :partner_scoped]

    get "/activity", Activity.Controller, :show
    get "/programs", Programs.Controller, :index
    resources "/members", Members.Controller, only: [:index, :show, :create]
    get "/members/:member_id/wallets", Wallets.Controller, :index
    get "/wallets/:id", Wallets.Controller, :show
    post "/wallets/:wallet_id/earn", Transactions.Controller, :earn
    post "/wallets/:wallet_id/redeem", Transactions.Controller, :redeem
    get "/wallets/:wallet_id/transactions", Transactions.Controller, :index
    get "/transactions", Transactions.Controller, :partner_index
    get "/transactions/:id", Transactions.Controller, :show
    post "/transactions/:transaction_id/reversal", Transactions.Controller, :reverse
    get "/webhook-events", WebhookEvents.Controller, :index
    get "/webhook-events/:id", WebhookEvents.Controller, :show
    post "/webhook-events/:id/redelivery", WebhookEvents.Controller, :redeliver
    resources "/imports", Imports.Controller, only: [:index, :show, :create]
    get "/imports/:import_id/rows", Imports.Controller, :rows
    get "/demo-receiver/deliveries", DemoDeliveries.Controller, :index
  end

  # A member's own wallets, history, and emails (D67).
  pipeline :member do
    plug LoyaltyEngineApi.Auth

    plug LoyaltyEngineApi.RequireRole,
      role: :member,
      code: "member_required",
      detail: "only a member sees their own wallets and history"
  end

  # The operator's views of every partner and member (D49), the onboarding of
  # partners (D51), the platform's summary (D53), the reconciliation of the
  # ledger (D55), the audit log (D57), and the operators themselves (D64).
  pipeline :operator do
    plug LoyaltyEngineApi.Auth

    plug LoyaltyEngineApi.RequireRole,
      role: :operator,
      code: "operator_required",
      detail: "only an operator sees every partner and member"
  end

  scope "/api/v1/operator", LoyaltyEngineApi.Operator do
    pipe_through [:api, :operator]

    resources "/partners", Partners.Controller, only: [:create, :index, :show]
    resources "/members", Members.Controller, only: [:index, :show]
    get "/summary", Summary.Controller, :show
    get "/reconciliation", Reconciliation.Controller, :show
    get "/audit-entries", AuditEntries.Controller, :index
    resources "/operators", Operators.Controller, only: [:index, :create, :delete]
  end

  scope "/api/v1", LoyaltyEngineApi do
    pipe_through :api

    post "/sign-in-links", Sessions.Controller, :request_link
    post "/sessions", Sessions.Controller, :create
    post "/email-verifications", MemberEmails.Controller, :verify
  end

  scope "/api/v1", LoyaltyEngineApi do
    pipe_through [:api, :authenticated]

    delete "/sessions/current", Sessions.Controller, :delete
    get "/me", Users.Controller, :show
    get "/me/tokens", Users.Controller, :list_tokens
    post "/me/tokens", Users.Controller, :create_token
    delete "/me/tokens/:id", Users.Controller, :revoke_token
  end

  scope "/api/v1", LoyaltyEngineApi do
    pipe_through [:api, :any_caller]

    get "/settings", Settings.Controller, :show
  end

  scope "/api/v1/me", LoyaltyEngineApi do
    pipe_through [:api, :member]

    get "/wallets", MemberWallets.Controller, :accounts
    get "/transactions", MemberWallets.Controller, :movements
    post "/emails", MemberEmails.Controller, :create
  end

  scope "/api/v1", LoyaltyEngineApi do
    pipe_through [:api, :partner_users_scoped]

    get "/api-keys", ApiKeys.Controller, :index
    post "/api-keys", ApiKeys.Controller, :create
    patch "/api-keys/:id", ApiKeys.Controller, :update
    delete "/api-keys/:id", ApiKeys.Controller, :revoke
    post "/api-keys/:id/archival", ApiKeys.Controller, :archive
    get "/users", PartnerUsers.Controller, :index
    post "/users", PartnerUsers.Controller, :create
    get "/webhook-endpoint", WebhookEndpoint.Controller, :show
    put "/webhook-endpoint", WebhookEndpoint.Controller, :put
    post "/webhook-endpoint/secret-rotation", WebhookEndpoint.Controller, :rotate_secret
  end

  # The local mailbox of the sign-in emails, in development only (D42).
  if Application.compile_env(:loyalty_engine_api, :dev_routes, false) do
    scope "/dev" do
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    # The internal document, with every operation, for the web client's
    # developers; it is not published (D63).
    scope "/dev/api" do
      pipe_through :api

      get "/openapi", OpenApiSpex.Plug.RenderSpec, []
      get "/docs", LoyaltyEngineApi.ApiDocs.Controller, :internal
    end
  end
end
