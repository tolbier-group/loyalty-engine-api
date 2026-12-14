defmodule LoyaltyEngine.Imports.PipelineTest do
  # The pipeline's processes share the test's connection and its doubles.
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import ExUnit.CaptureLog
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import Mox

  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Bridges.ImportWebhooks
  alias LoyaltyEngine.Bridges.LedgerMembers
  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Imports.CompletionNotifierMock
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Pipeline
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Imports.RowQueueMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Ledger.PointsMoverMock
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.SqlConstraints
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore
  alias LoyaltyEngine.Webhooks.Event

  setup :set_mox_global

  # The doubles that notify an enrolment and a movement have no stub, so a
  # notice fails its row.
  setup do
    for adapter <- [
          ImportStore,
          MemberStore,
          WalletStore,
          LedgerStore,
          LedgerMembers,
          PartnerStore,
          EntryStore
        ],
        do: stub_with_adapter(adapter)

    stub(CompletionNotifierMock, :notify, fn %Import{} -> :ok end)

    %{partner: Partners.demo_partner_id()}
  end

  defp customer(line, reference, email, name \\ "Ada") do
    %{
      line: line,
      record: :customer,
      customer_reference: reference,
      data: %{name: name, email: email}
    }
  end

  defp operation(line, reference, id, type, amount) do
    %{
      line: line,
      record: :operation,
      customer_reference: reference,
      data: %{operation_id: id, type: type, currency: "DEMO", amount: amount}
    }
  end

  # The balance of the partner's customer, in its only program.
  defp balance(partner, reference) do
    {:ok, %{member: %{public_id: id}}} = Members.fetch_member_by_reference(partner, reference)
    %{^id => [wallet]} = Ledger.list_wallets_by_members(partner, [id])
    Enum.map(wallet.accounts, & &1.balance)
  end

  defp enrol!(partner, reference, email) do
    attrs = %{customer_reference: reference, name: "Ada", email: email}

    {:ok, _enrolment} =
      Members.enrol(partner, attrs, LoyaltyEngine.TestActors.test_actor(), notify: false)
  end

  defp import!(partner, rows) do
    user = SqlConstraints.insert_user!("importer#{System.unique_integer([:positive])}@x.example")

    {:ok, import} =
      ImportStore.insert_import(
        Import.new(partner, {:user, user, "ada@example.com"}, length(rows)),
        rows
      )

    import
  end

  # Runs the function with the pipeline, which stops before the test ends and
  # its doubles with it.
  defp with_pipeline(fun) do
    start_supervised!({Pipeline, poll_interval: 10, batch_timeout: 10})
    fun.()
    stop_supervised!(Pipeline)
  end

  # The status and reason of each row, by line.
  defp outcomes(import) do
    Repo.all(
      from r in Row,
        where: r.import_id == ^import.id,
        order_by: r.line,
        select: {r.status, r.reason}
    )
  end

  # Waits until the database has the outcomes, up to two seconds.
  defp assert_outcomes(import, expected, tries \\ 200) do
    actual = outcomes(import)

    if actual != expected and tries > 0 do
      Process.sleep(10)
      assert_outcomes(import, expected, tries - 1)
    else
      assert actual == expected
    end
  end

  test "[BE_10_3] a pending customer enrols an unknown customer", %{partner: partner} do
    import = import!(partner, [customer(1, "C-1", "ada@example.com")])
    with_pipeline(fn -> assert_outcomes(import, [{:applied, nil}]) end)

    assert {:ok, %{entries: [%{customer_reference: "C-1", name: "Ada"}]}} =
             Members.list_members(partner, %{})

    assert SqlConstraints.count("ledger.wallets") == 1
  end

  test "[BE_10_3] applies the rows of a customer in the order of the file", %{partner: partner} do
    names = for n <- 1..30, do: "Name #{n}"

    rows =
      for {name, line} <- Enum.with_index(names, 1),
          do: customer(line, "C-1", "ada@example.com", name)

    import = import!(partner, rows)
    with_pipeline(fn -> assert_outcomes(import, List.duplicate({:applied, nil}, 30)) end)
    assert {:ok, %{entries: [%{name: "Name 30"}]}} = Members.list_members(partner, %{})
  end

  test "[BE_10_3] a customer applied but not stored as such is applied again", %{
    partner: partner
  } do
    import = import!(partner, [customer(1, "C-1", "ada@example.com")])
    test = self()

    # The first batch is not stored, and the next ones are.
    expect(RowQueueMock, :settle, fn _outcomes ->
      send(test, :not_stored)
      raise "the database went away"
    end)

    # An expectation drops the stub set before it.
    stub_with_adapter(ImportStore)

    log =
      capture_log(fn ->
        with_pipeline(fn -> assert_outcomes(import, [{:applied, nil}]) end)
      end)

    assert_received :not_stored
    assert log =~ "the database went away"
    assert SqlConstraints.count("members.members") == 1
    assert SqlConstraints.count("members.enrolments") == 1
  end

  test "[BE_10_3] takes the rows of an import that arrives while it runs", %{partner: partner} do
    with_pipeline(fn ->
      first = import!(partner, [customer(1, "C-1", "ada@example.com")])
      assert_outcomes(first, [{:applied, nil}])

      second = import!(partner, [customer(1, "C-2", "bob@example.com")])
      assert_outcomes(second, [{:applied, nil}])
    end)
  end

  test "[BE_10_4] an operation waits for the customers of its file", %{partner: partner} do
    import =
      import!(partner, [
        customer(1, "C-1", "ada@example.com"),
        customer(2, "C-2", "bob@example.com"),
        operation(3, "C-1", "op-1", "earn", 100)
      ])

    # What is pending when the operation is first taken from the queue.
    test = self()

    stub(RowQueueMock, :list_pending, fn limit, except ->
      {:ok, rows} = ImportStore.list_pending(limit, except)

      if Enum.any?(rows, &(&1.record == :operation)),
        do: send(test, {:released, outcomes(import)})

      {:ok, rows}
    end)

    with_pipeline(fn -> assert_outcomes(import, List.duplicate({:applied, nil}, 3)) end)

    assert_received {:released, [{:applied, nil}, {:applied, nil}, {:pending, nil}]}
  end

  test "[BE_10_4] applies the operations of a customer in order, and completes the import", %{
    partner: partner
  } do
    import =
      import!(partner, [
        customer(1, "C-1", "ada@example.com"),
        operation(2, "C-1", "op-1", "earn", 100),
        operation(3, "C-1", "op-2", "redeem", 70),
        operation(4, "C-1", "op-3", "earn", 20),
        operation(5, "C-1", "op-4", "redeem", 50)
      ])

    with_pipeline(fn -> assert_outcomes(import, List.duplicate({:applied, nil}, 5)) end)

    assert balance(partner, "C-1") == [0]
    assert Repo.get!(Import, import.id).status == :completed
  end

  test "[BE_10_4] a failed row does not stop the others", %{partner: partner} do
    import =
      import!(partner, [
        customer(1, "C-1", "ada@example.com"),
        customer(2, "C-2", "nope"),
        operation(3, "C-1", "op-1", "redeem", 1),
        operation(4, "C-2", "op-2", "earn", 5),
        operation(5, "C-1", "op-3", "earn", 10)
      ])

    with_pipeline(fn ->
      assert_outcomes(import, [
        {:applied, nil},
        {:failed, "email_invalid_format"},
        {:failed, "insufficient_balance"},
        {:failed, "unknown_customer"},
        {:applied, nil}
      ])
    end)

    assert balance(partner, "C-1") == [10]
    assert Repo.get!(Import, import.id).status == :completed
  end

  test "[BE_10_4] the same file uploaded again moves no points", %{partner: partner} do
    rows = [
      customer(1, "C-1", "ada@example.com"),
      operation(2, "C-1", "op-1", "earn", 100),
      operation(3, "C-1", "op-2", "redeem", 30)
    ]

    first = import!(partner, rows)
    second = import!(partner, rows)

    with_pipeline(fn ->
      for import <- [first, second],
          do: assert_outcomes(import, List.duplicate({:applied, nil}, 3))
    end)

    assert balance(partner, "C-1") == [70]
    assert SqlConstraints.count("ledger.transactions") == 2
  end

  test "[BE_10_6] an import records one event, when it ends, and none of its operations", %{
    partner: partner
  } do
    for adapter <- [ImportWebhooks, EndpointStore, EventStore], do: stub_with_adapter(adapter)

    import =
      import!(partner, [
        customer(1, "C-1", "ada@example.com"),
        operation(2, "C-1", "op-1", "earn", 100),
        operation(3, "C-1", "op-2", "redeem", 101)
      ])

    with_pipeline(fn ->
      assert_outcomes(import, [
        {:applied, nil},
        {:applied, nil},
        {:failed, "insufficient_balance"}
      ])
    end)

    assert [%Event{type: :"import.completed"} = event] = Repo.all(Event)
    assert event.import_id == import.public_id

    assert %{"data" => %{"totalRows" => 3, "appliedRows" => 2, "failedRows" => 1}} =
             Jason.decode!(event.payload)
  end

  test "[BE_10_6] an import whose end is not notified does not end, and is tried again", %{
    partner: partner
  } do
    import = import!(partner, [customer(1, "C-1", "ada@example.com")])
    test = self()

    CompletionNotifierMock
    |> expect(:notify, fn _import ->
      send(test, :not_notified)
      raise "no endpoint"
    end)
    |> expect(:notify, fn _import -> :ok end)

    log =
      capture_log(fn ->
        with_pipeline(fn -> assert_outcomes(import, [{:applied, nil}]) end)
      end)

    assert_received :not_notified
    assert log =~ "no endpoint"
    verify!(CompletionNotifierMock)
    assert Repo.get!(Import, import.id).status == :completed
  end

  test "[BE_10_9] a batch of outcomes waits for an unavailable database", %{partner: partner} do
    enrol!(partner, "C-1", "ada@example.com")
    import = import!(partner, [operation(1, "C-1", "op-1", "earn", 100)])
    test = self()

    stub(PointsMoverMock, :earn, fn partner, request ->
      send(test, :earned)
      LedgerStore.earn(partner, request)
    end)

    expect(RowQueueMock, :settle, fn _outcomes ->
      raise DBConnection.ConnectionError, "the database went away"
    end)

    expect(RowQueueMock, :settle, fn [{%Row{line: 1}, _outcome}] = outcomes ->
      ImportStore.settle(outcomes)
    end)

    log =
      capture_log(fn ->
        with_pipeline(fn -> assert_outcomes(import, [{:applied, nil}]) end)
      end)

    assert log =~ "the database is unavailable"
    verify!(RowQueueMock)

    # The batch is tried again, and not the row.
    assert_received :earned
    refute_received :earned
  end

  test "[BE_10_9] a failed row whose outcome cannot be stored holds its customer's next rows", %{
    partner: partner
  } do
    enrol!(partner, "C-1", "ada@example.com")

    import =
      import!(partner, [
        operation(1, "C-1", "op-1", "redeem", 5),
        operation(2, "C-1", "op-2", "earn", 10)
      ])

    expect(RowQueueMock, :settle, fn [{%Row{line: 1}, {:failed, _reason}}] -> raise "boom" end)
    # An expectation drops the stub set before it.
    stub_with_adapter(ImportStore)

    log =
      capture_log(fn ->
        with_pipeline(fn ->
          assert_outcomes(import, [{:failed, "insufficient_balance"}, {:applied, nil}])
        end)
      end)

    assert log =~ "boom"
    assert balance(partner, "C-1") == [10]
  end
end
