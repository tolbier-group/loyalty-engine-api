defmodule LoyaltyEngine.Imports.RecoveryTest do
  # These tests commit for real: a process killed while it uses a connection
  # must leave PostgreSQL to roll back its transaction, which the sandbox
  # would hide. They are not async, and each one deletes what it committed.
  use ExUnit.Case, async: false

  @moduletag :integration
  # The killed processes log their end.
  @moduletag :capture_log

  import Ecto.Query, only: [from: 2]
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import Mox

  alias Ecto.Adapters.SQL.Sandbox
  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Bridges.ImportWebhooks
  alias LoyaltyEngine.Bridges.LedgerMembers
  alias LoyaltyEngine.Bridges.PartnerWebhooks
  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Pipeline
  alias LoyaltyEngine.Imports.PipelineSupervisor
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Imports.RowQueueMock
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Ledger.PointsMoverMock
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.SqlConstraints
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore
  alias LoyaltyEngine.Webhooks.Event

  @customers 5
  # Of each customer: an earn of 10 and a redemption of 7, in turns. A
  # redemption that overtook its earn could find too few points.
  @operations 10
  @earned 10
  @redeemed 7
  @balance div(@operations, 2) * (@earned - @redeemed)

  # The operation, an earn, at which the pipeline crashes.
  @crash_at "op-3-5"

  setup :set_mox_global

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    stub_with_adapters()
    partner!()
  end

  for {moment, description} <- [
        in_movement: "a movement is not committed yet",
        after_movement: "a movement is committed, but not its row's outcome",
        in_settlement: "the outcomes of a batch are not committed yet"
      ] do
    test "[BE_10_7] an import whose pipeline crashes while #{description} loses and duplicates nothing",
         %{partner: partner} = context do
      import = import!(context, file(context.currency))
      stall(unquote(moment))
      start_pipeline()
      assert_receive {:stalled, _pid}, 10_000
      crash_pipeline()

      assert %Import{status: :processing} = Repo.get!(Import, import.id)
      assert count_rows(import, :pending) > 0
      assert count_movements(partner) > 0

      stub_with_adapters()
      start_pipeline()
      await_completion(import)

      assert_applied_once(partner, import)
    end
  end

  test "[BE_10_9] a redemption rejected before a crash is not applied after it",
       %{
         partner: partner,
         currency: currency
       } = context do
    ada = %{customer_reference: "C-3", name: "Ada", email: "ada-#{currency}@recovery.example"}

    {:ok, _enrolment} =
      Members.enrol(partner, ada, LoyaltyEngine.TestActors.test_actor(), notify: false)

    # With no points yet, the redemption is rejected. The points that the next
    # operation earns would pay for it on a second try.
    import =
      import!(context, [
        operation(3, 4, currency, "redeem", 5),
        operation(3, 5, currency, "earn", 10)
      ])

    stall(:after_movement)
    # No batch of outcomes is stored before the crash.
    start_pipeline(60_000)
    assert_receive {:stalled, _pid}, 10_000
    crash_pipeline()

    stub_with_adapters()
    start_pipeline()
    await_completion(import)

    assert [%Row{status: :failed, reason: "insufficient_balance"}, %Row{status: :applied}] =
             Repo.all(from r in Row, where: r.import_id == ^import.id, order_by: r.line)

    assert balance(partner, "C-3") == 10
    assert Ledger.reconcile() == {:ok, []}
  end

  for {stage, moment} <- [
        Producer_0: :after_movement,
        Processor_default_0: :after_movement,
        Batcher_default: :after_movement,
        BatchProcessor_default_0: :in_settlement
      ] do
    test "[BE_10_11] an import whose #{stage} dies alone loses and duplicates nothing",
         %{partner: partner} = context do
      import = import!(context, file(context.currency))
      stall(unquote(moment))
      # Some outcomes wait in the batcher.
      start_pipeline(200)
      assert_receive {:stalled, pid}, 10_000
      assert %Import{status: :processing} = Repo.get!(Import, import.id)

      stub_with_adapters()
      kill_stage(unquote(stage))
      send(pid, :go_on)
      await_completion(import)

      assert_applied_once(partner, import)
    end
  end

  test "[BE_10_11] a redemption rejected is not applied when the producer dies and reads it again",
       %{partner: partner, currency: currency} = context do
    ada = %{customer_reference: "C-3", name: "Ada", email: "ada-#{currency}@recovery.example"}

    {:ok, _enrolment} =
      Members.enrol(partner, ada, LoyaltyEngine.TestActors.test_actor(), notify: false)

    # While the first operation stalls, the processor has the others.
    import =
      import!(context, [
        operation(3, 5, currency, "earn", 1),
        operation(3, 6, currency, "redeem", 5),
        operation(3, 7, currency, "earn", 10)
      ])

    stall(:after_movement)
    start_pipeline()
    assert_receive {:stalled, pid}, 10_000
    stub_with_adapters()
    kill_stage(:Producer_0)
    # Time enough for a new producer to send again the rows still pending.
    Process.sleep(500)
    send(pid, :go_on)
    await_completion(import)

    assert [:applied, :failed, :applied] =
             Repo.all(
               from r in Row, where: r.import_id == ^import.id, order_by: r.line, select: r.status
             )

    # None of them is applied later either.
    Process.sleep(200)
    assert balance(partner, "C-3") == 11
  end

  test "[BE_10_14] deletes only its own rows", %{currency: currency} = context do
    import = import!(context, file(currency))
    other = partner!()
    other_import = import!(other, file(other.currency))
    start_pipeline()
    await_completion(import)
    await_completion(other_import)

    delete_rows(context)

    assert_applied_once(other.partner, other_import)
    assert Repo.get(Import, import.id) == nil
    assert {:ok, %{total: 0}} = Members.list_members(context.partner, %{})
  end

  test "[BE_11_7] a stored file wakes the pipeline at once, without waiting for its poll",
       %{partner: partner} = context do
    test = self()

    stub(RowQueueMock, :list_pending, fn limit, except ->
      send(test, :listed)
      ImportStore.list_pending(limit, except)
    end)

    # A poll longer than the wait for the import: only the notification of its
    # rows, and the reads after each acknowledgement, which release the
    # operations that waited for their customers, can apply it in time.
    start_pipeline(10, 60_000)
    assert_receive :listed, 5_000

    import = import!(context, file(context.currency))
    await_completion(import)

    assert_applied_once(partner, import)
  end

  # A partner with a program and a user, whose rows, and those of their
  # customers, are deleted when the test ends. Their names are of no other run.
  defp partner! do
    currency = "R" <> Base.encode16(:crypto.strong_rand_bytes(4))
    {:ok, %{public_id: partner}} = Partners.register(%{name: "Recovery #{currency}"})
    user = SqlConstraints.insert_user!("#{currency}@recovery.example")
    context = %{partner: partner, actor: {:user, user, "ada@example.com"}, currency: currency}
    on_exit(fn -> delete_rows(context) end)

    {:ok, _program} = Ledger.create_program(partner, %{name: "Points", currency: currency})
    context
  end

  # Every operation of the file was applied, once.
  defp assert_applied_once(partner, import) do
    assert count_rows(import, :applied) == @customers * (@operations + 1)
    assert count_movements(partner) == @customers * @operations
    assert transactions_by_operation(import) == transactions_by_key(partner)
    for number <- 1..@customers, do: assert(balance(partner, "C-#{number}") == @balance)
    assert Ledger.reconcile() == {:ok, []}

    assert [%Event{type: :"import.completed"}] =
             Repo.all(from e in Event, where: e.partner_id == ^partner)
  end

  defp stub_with_adapters do
    for adapter <- [
          EntryStore,
          ImportStore,
          ImportWebhooks,
          MemberStore,
          WalletStore,
          LedgerStore,
          LedgerMembers,
          ProgramStore,
          PartnerStore,
          PartnerWebhooks,
          EndpointStore,
          EventStore
        ],
        do: stub_with_adapter(adapter)
  end

  # A file of customers and then their operations, those of each one mixed
  # with the others'.
  defp file(currency) do
    customers = for number <- 1..@customers, do: customer(number, currency)

    operations =
      for turn <- 1..@operations, number <- 1..@customers, do: operation(number, turn, currency)

    customers ++ operations
  end

  defp import!(%{partner: partner, actor: actor}, records) do
    rows = Enum.with_index(records, &Map.put(&1, :line, &2 + 1))
    {:ok, import} = ImportStore.insert_import(Import.new(partner, actor, length(rows)), rows)
    import
  end

  defp customer(number, currency) do
    %{
      record: :customer,
      customer_reference: "C-#{number}",
      data: %{name: "Ada", email: "customer#{number}-#{currency}@recovery.example"}
    }
  end

  defp operation(number, turn, currency) do
    {type, amount} = if rem(turn, 2) == 1, do: {"earn", @earned}, else: {"redeem", @redeemed}
    operation(number, turn, currency, type, amount)
  end

  defp operation(number, turn, currency, type, amount) do
    %{
      record: :operation,
      customer_reference: "C-#{number}",
      data: %{
        operation_id: "op-#{number}-#{turn}",
        type: type,
        currency: currency,
        amount: amount
      }
    }
  end

  # Makes the pipeline stop at a moment, until it is killed or told to go on.
  defp stall(:in_movement) do
    test = self()
    at_crash(fn earn -> stall_uncommitted(earn, test) end)
  end

  defp stall(:after_movement) do
    test = self()
    at_crash(fn earn -> stall_after(earn, test) end)
  end

  defp stall(:in_settlement) do
    test = self()

    stub(RowQueueMock, :settle, fn outcomes ->
      settle = fn -> ImportStore.settle(outcomes) end

      if operations?(outcomes), do: stall_uncommitted(settle, test), else: settle.()
    end)
  end

  # Gives the earn of the operation at which to crash to the function.
  defp at_crash(fun) do
    stub(PointsMoverMock, :earn, fn partner, request ->
      earn = fn -> LedgerStore.earn(partner, request) end
      if String.ends_with?(request.idempotency_key, @crash_at), do: fun.(earn), else: earn.()
    end)
  end

  defp operations?(outcomes),
    do: Enum.any?(outcomes, fn {row, _outcome} -> row.record == :operation end)

  defp stall_uncommitted(fun, test), do: Repo.transact(fn -> stall_after(fun, test) end)

  defp stall_after(fun, test) do
    result = fun.()
    send(test, {:stalled, self()})

    receive do
      :go_on -> result
    end
  end

  defp start_pipeline(batch_timeout \\ 10, poll_interval \\ 10) do
    {PipelineSupervisor, poll_interval: poll_interval, batch_timeout: batch_timeout}
    |> Supervisor.child_spec(restart: :temporary)
    |> start_supervised!()
  end

  # Kills every process of the pipeline at once, from its top, so none has the
  # time to drain or to be restarted, as when the machine goes down.
  defp crash_pipeline do
    top = Process.whereis(PipelineSupervisor)
    references = for pid <- [top | descendants(top)], do: {pid, Process.monitor(pid)}
    for {pid, _reference} <- references, do: Process.exit(pid, :kill)
    for {_pid, reference} <- references, do: assert_receive({:DOWN, ^reference, _, _, _}, 5_000)
  end

  # Kills only a process of the pipeline, by the name that Broadway gives it.
  defp kill_stage(stage) do
    :"#{Pipeline}.Broadway.#{stage}" |> Process.whereis() |> Process.exit(:kill)
  end

  defp descendants(top) do
    for pid <- Process.list(),
        {:dictionary, dictionary} <- [Process.info(pid, :dictionary)],
        ancestors = Keyword.get(dictionary, :"$ancestors", []),
        top in ancestors or PipelineSupervisor in ancestors or Pipeline in ancestors,
        do: pid
  end

  # Waits until the import is completed, up to ten seconds.
  defp await_completion(import, tries \\ 500) do
    completed? = Repo.get!(Import, import.id).status == :completed

    cond do
      completed? ->
        :ok

      tries > 0 ->
        Process.sleep(20)
        await_completion(import, tries - 1)

      true ->
        flunk("the import did not end")
    end
  end

  defp count_rows(import, status) do
    Repo.aggregate(
      from(r in Row, where: r.import_id == ^import.id and r.status == ^status),
      :count
    )
  end

  defp count_movements(partner), do: partner |> transactions_by_key() |> map_size()

  # The partner's transactions, by the operation that each one's key names.
  defp transactions_by_key(partner) do
    prefix = "import:#{partner}:"

    from(t in Transaction, where: like(t.idempotency_key, ^"#{prefix}%"))
    |> Repo.all()
    |> Map.new(&{String.replace_prefix(&1.idempotency_key, prefix, ""), &1.public_id})
  end

  defp transactions_by_operation(import) do
    from(r in Row, where: r.import_id == ^import.id and r.record == :operation)
    |> Repo.all()
    |> Map.new(&{&1.data["operation_id"], &1.transaction_id})
  end

  defp balance(partner, reference) do
    {:ok, %{member: %{public_id: id}}} = Members.fetch_member_by_reference(partner, reference)
    %{^id => [%{accounts: [account]}]} = Ledger.list_wallets_by_members(partner, [id])
    account.balance
  end

  # The ledger and the audit log reject deletes by trigger, so this turns the
  # triggers off for its own transaction, which needs a superuser, as the test
  # database's is.
  defp delete_rows(%{partner: partner, actor: {:user, user, "ada@example.com"}}) do
    partner = Ecto.UUID.dump!(partner)

    accounts =
      "SELECT a.id FROM ledger.accounts a JOIN ledger.programs p ON p.id = a.program_id AND p.partner_id = $1"

    events = "SELECT id FROM webhooks.events WHERE partner_id = $1"
    imports = "SELECT id FROM imports.imports WHERE partner_id = $1"
    members = "SELECT member_id FROM members.enrolments WHERE partner_id = $1"

    Repo.transaction(fn ->
      Repo.query!("SET LOCAL session_replication_role = replica")

      for delete <- [
            "oban.oban_jobs WHERE (args->>'event_id')::bigint IN (#{events})",
            "webhooks.events WHERE partner_id = $1",
            "webhooks.endpoints WHERE partner_id = $1",
            "imports.rows WHERE import_id IN (#{imports})",
            "imports.imports WHERE partner_id = $1",
            "ledger.transactions WHERE id IN (SELECT transaction_id FROM ledger.entries WHERE account_id IN (#{accounts}))",
            "ledger.entries WHERE account_id IN (#{accounts})",
            "ledger.accounts WHERE id IN (#{accounts})",
            "ledger.programs WHERE partner_id = $1",
            "ledger.wallets WHERE member_id IN (SELECT public_id FROM members.members WHERE id IN (#{members}))",
            "members.members WHERE id IN (#{members})",
            "members.enrolments WHERE partner_id = $1",
            "partners.partners WHERE public_id = $1",
            "audit.entries WHERE partner_id = $1"
          ],
          do: Repo.query!("DELETE FROM #{delete}", [partner])

      Repo.query!("DELETE FROM identity.users WHERE public_id = $1", [Ecto.UUID.dump!(user)])
    end)
  end
end
