defmodule LoyaltyEngine.DataCase do
  @moduledoc """
  Test case for tests that use the database. Each test runs inside its own SQL
  sandbox transaction, rolled back when it ends, and gets `Repo`, `Ecto`,
  `Ecto.Changeset`, and `Ecto.Query`. The sandbox is shared with other processes
  unless the test is `async: true`.
  """

  # Test support only: ConnCase in the API application reuses the sandbox setup,
  # and this module needs the Repo, so boundary checks are disabled for it.
  use Boundary, top_level?: true, check: [in: false, out: false]
  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox
  alias LoyaltyEngine.Infrastructure.Repo

  using do
    quote do
      alias LoyaltyEngine.Infrastructure.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import LoyaltyEngine.DataCase
    end
  end

  setup tags do
    LoyaltyEngine.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Puts the repository sandbox in manual mode. Each test helper calls it once,
  so test bootstraps do not need to know the repository.
  """
  def enable_manual_sandbox do
    Sandbox.mode(Repo, :manual)
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
  end

  @doc """
  Makes the audit log's doubles use its real store (D57), and the ledger's
  member lookup its bridge, which names a movement's member in its entry,
  for tests where every successful write records an entry.
  """
  def stub_audit_log do
    LoyaltyEngine.PortDoubles.stub_with_adapter(LoyaltyEngine.Audit.Adapters.Ecto.EntryStore)
    LoyaltyEngine.PortDoubles.stub_with_adapter(LoyaltyEngine.Bridges.LedgerMembers)
  end

  @doc """
  Makes every movement notify through the real webhooks adapters (D62), for
  tests of the API: a registered partner gets its endpoint at the demo
  receiver, and its movements record events.
  """
  def stub_webhooks do
    LoyaltyEngine.PortDoubles.stub_with_adapter(LoyaltyEngine.Bridges.MovementWebhooks)
    LoyaltyEngine.PortDoubles.stub_with_adapter(LoyaltyEngine.Bridges.PartnerWebhooks)

    LoyaltyEngine.PortDoubles.stub_with_adapter(LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore)

    LoyaltyEngine.PortDoubles.stub_with_adapter(
      LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore
    )
  end

  @doc """
  Turns changeset errors into a map of field names to messages, with their
  `%{key}` placeholders replaced by the error values.
  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
