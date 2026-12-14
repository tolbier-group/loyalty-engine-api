defmodule LoyaltyEngine.PortDoubles do
  @moduledoc """
  The Mox doubles of the domain ports: one per port, named after it in its
  context, such as `LoyaltyEngine.Ledger.PointsMoverMock` (D38). The test
  configuration selects them, and each test sets its own expectations, so
  tests that use them can run async.
  """

  @ports [
    LoyaltyEngine.Health.Ports.DatabaseChecker,
    LoyaltyEngine.Members.Ports.MemberEnroller,
    LoyaltyEngine.Members.Ports.EnrolmentNotifier,
    LoyaltyEngine.Members.Ports.MemberDirectory,
    LoyaltyEngine.Members.Ports.MemberCatalog,
    LoyaltyEngine.Partners.Ports.PartnerRegistrar,
    LoyaltyEngine.Partners.Ports.RegistrationNotifier,
    LoyaltyEngine.Partners.Ports.PartnerFetcher,
    LoyaltyEngine.Partners.Ports.PartnerCatalog,
    LoyaltyEngine.Ledger.Ports.WalletOpener,
    LoyaltyEngine.Ledger.Ports.WalletDirectory,
    LoyaltyEngine.Ledger.Ports.PointsMover,
    LoyaltyEngine.Ledger.Ports.MovementNotifier,
    LoyaltyEngine.Ledger.Ports.MemberLookup,
    LoyaltyEngine.Ledger.Ports.TransactionHistory,
    LoyaltyEngine.Ledger.Ports.ProgramCreator,
    LoyaltyEngine.Ledger.Ports.ProgramDirectory,
    LoyaltyEngine.Ledger.Ports.ActivitySummarizer,
    LoyaltyEngine.Ledger.Ports.LedgerOverview,
    LoyaltyEngine.Ledger.Ports.LedgerReconciler,
    LoyaltyEngine.Identity.Ports.UserRegistrar,
    LoyaltyEngine.Identity.Ports.UserDirectory,
    LoyaltyEngine.Identity.Ports.OperatorRoster,
    LoyaltyEngine.Identity.Ports.DemoLinkManager,
    LoyaltyEngine.Identity.Ports.SignInLinkIssuer,
    LoyaltyEngine.Identity.Ports.InvitationIssuer,
    LoyaltyEngine.Identity.Ports.SessionStarter,
    LoyaltyEngine.Identity.Ports.EmailVerifier,
    LoyaltyEngine.Identity.Ports.TokenVerifier,
    LoyaltyEngine.Identity.Ports.PersonalTokenManager,
    LoyaltyEngine.Identity.Ports.ApiKeyManager,
    LoyaltyEngine.Identity.Ports.ApiKeyVerifier,
    LoyaltyEngine.Identity.Ports.SignInLinkSender,
    LoyaltyEngine.Identity.Ports.MemberLookup,
    LoyaltyEngine.Identity.Ports.MemberLinker,
    LoyaltyEngine.Imports.Ports.ImportRecorder,
    LoyaltyEngine.Imports.Ports.ImportHistory,
    LoyaltyEngine.Imports.Ports.RowQueue,
    LoyaltyEngine.Imports.Ports.CompletionNotifier,
    LoyaltyEngine.Audit.Ports.EntryRecorder,
    LoyaltyEngine.Audit.Ports.EntryCatalog,
    LoyaltyEngine.Webhooks.Ports.EndpointRegistrar,
    LoyaltyEngine.Webhooks.Ports.EventRecorder,
    LoyaltyEngine.Webhooks.Ports.DeliveryLog,
    LoyaltyEngine.Webhooks.Ports.EventHistory,
    LoyaltyEngine.Webhooks.Ports.WebhookSender
  ]

  @doc "The ports that have a double."
  def ports, do: @ports

  @doc "The double of a port: `<Context>.<Port>Mock`."
  def mock(port) do
    [app, context | _rest] = Module.split(port)
    Module.concat([app, context, "#{port |> Module.split() |> List.last()}Mock"])
  end

  @doc """
  Makes the doubles of every port an adapter implements delegate to it, for
  tests that need the real adapter.
  """
  def stub_with_adapter(adapter) do
    behaviours =
      adapter.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    for port <- behaviours, port in @ports do
      Mox.stub_with(mock(port), adapter)
    end

    :ok
  end
end

for port <- LoyaltyEngine.PortDoubles.ports() do
  Mox.defmock(LoyaltyEngine.PortDoubles.mock(port), for: port)
end
