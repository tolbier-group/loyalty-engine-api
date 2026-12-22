defmodule LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStoreConcurrencyTest do
  # These tests commit for real: each operation runs on its own connection,
  # outside the sandbox transaction, so PostgreSQL locks, unique indexes, and
  # rollbacks behave as in production. They are not async, and each one uses
  # its own program and cleans up the rows it committed.
  use ExUnit.Case, async: false

  @moduletag :integration

  # The programs these tests insert belong to the demo partner.
  @partner LoyaltyEngine.Partners.demo_partner_id()

  alias Ecto.Adapters.SQL.Sandbox
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.SqlConstraints

  @tasks 8

  setup do
    currency = "C#{System.unique_integer([:positive])}"

    ids =
      unboxed(fn ->
        member_id = SqlConstraints.insert_member!("#{currency}@example.com")
        wallet_id = SqlConstraints.insert_wallet!(member_id)
        program_id = SqlConstraints.insert_program!(currency)
        SqlConstraints.insert_system_account!(program_id, "issuance")
        SqlConstraints.insert_system_account!(program_id, "redemption")

        %{rows: [[public_id]]} =
          Repo.query!("SELECT public_id FROM ledger.wallets WHERE id = $1", [wallet_id])

        %{member_id: member_id, wallet_id: wallet_id, wallet: Ecto.UUID.load!(public_id)}
        |> Map.put(:program_id, program_id)
      end)

    on_exit(fn -> unboxed(fn -> delete_committed_rows(ids) end) end)
    Map.put(ids, :currency, currency)
  end

  test "[BE_6_11] concurrent redemptions never overdraw, one transaction per success", ctx do
    {:ok, _earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "earn")) end)

    results =
      concurrently(fn i ->
        LedgerStore.redeem(@partner, movement(ctx, :redeem, 30, "redeem-#{i}"))
      end)

    assert Enum.count(results, &match?({:ok, %Transaction{}}, &1)) == 3
    assert Enum.count(results, &(&1 == {:error, :insufficient_balance})) == @tasks - 3
    assert balance(ctx) == 10
    assert transaction_count(ctx, "redeem") == 3
    assert entries_sum(ctx) == 0
  end

  test "[BE_6_11] concurrent first earns open one member account and add up", ctx do
    results =
      concurrently(fn i -> LedgerStore.earn(@partner, movement(ctx, :earn, 10, "earn-#{i}")) end)

    assert Enum.all?(results, &match?({:ok, %Transaction{}}, &1))
    assert member_account_count(ctx) == 1
    assert balance(ctx) == 10 * @tasks
  end

  test "[BE_6_11] concurrent retries of an earn apply it once", ctx do
    results =
      concurrently(fn _i -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "order-42")) end)

    assert [{:ok, %Transaction{id: id}}] = Enum.uniq_by(results, fn {:ok, t} -> t.id end)
    assert is_integer(id)
    assert balance(ctx) == 100
    assert transaction_count(ctx, "earn") == 1
  end

  test "[BE_6_11] a sequential retry after the commit returns the original transaction", ctx do
    request = movement(ctx, :earn, 100, "order-42")
    {:ok, original} = run(fn -> LedgerStore.earn(@partner, request) end)

    assert {:ok, %Transaction{id: id}} = run(fn -> LedgerStore.earn(@partner, request) end)
    assert id == original.id
    assert balance(ctx) == 100
  end

  test "[BE_6_11] concurrent requests reusing a key for different amounts apply only one",
       ctx do
    results =
      concurrently(fn i ->
        LedgerStore.earn(@partner, movement(ctx, :earn, 10 * i, "order-42"))
      end)

    assert [{:ok, %Transaction{} = applied}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert Enum.count(results, &(&1 == {:error, :idempotency_key_reused})) == @tasks - 1
    assert balance(ctx) == Enum.find(applied.entries, &(&1.amount > 0)).amount
  end

  test "[BE_6_11] concurrent reversals of one transaction reverse it once", ctx do
    {:ok, earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "earn")) end)

    results = concurrently(fn i -> LedgerStore.reverse(@partner, reversal(earn, "undo-#{i}")) end)

    assert Enum.count(results, &match?({:ok, %Transaction{type: :reversal}}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :already_reversed})) == @tasks - 1
    assert balance(ctx) == 0
    assert transaction_count(ctx, "reversal") == 1
  end

  test "[BE_6_11] a redemption that fails partway commits nothing, not even its account",
       ctx do
    assert {:error, :insufficient_balance} =
             run(fn -> LedgerStore.redeem(@partner, movement(ctx, :redeem, 30, "discount-7")) end)

    assert member_account_count(ctx) == 0
    assert transaction_count(ctx, "redeem") == 0
    assert entries_sum(ctx) == 0

    {:ok, _earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 30, "earn")) end)

    assert {:ok, %Transaction{}} =
             run(fn -> LedgerStore.redeem(@partner, movement(ctx, :redeem, 30, "discount-7")) end)
  end

  test "[BE_6_11] a reversal that fails partway commits nothing", ctx do
    {:ok, earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "earn")) end)

    {:ok, _redeem} =
      run(fn -> LedgerStore.redeem(@partner, movement(ctx, :redeem, 60, "spend")) end)

    assert {:error, :insufficient_balance} =
             run(fn -> LedgerStore.reverse(@partner, reversal(earn, "undo")) end)

    assert balance(ctx) == 40
    assert transaction_count(ctx, "reversal") == 0
    assert entry_count(ctx) == 4
  end

  test "[BE_6_15] rejects entries appended to a transaction committed earlier", ctx do
    {:ok, earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "earn")) end)
    [issuance, member] = Enum.map(earn.entries, & &1.account_id)

    append = fn ->
      Repo.transaction(fn ->
        Repo.query!(SqlConstraints.insert_entry_sql(), [earn.id, issuance, -50])
        Repo.query!(SqlConstraints.insert_entry_sql(), [earn.id, member, 50])
      end)
    end

    assert_raise Postgrex.Error, ~r/restrict_violation/, fn -> run(append) end
    assert entry_count(ctx) == 2
  end

  test "[BE_11_40] concurrent redemptions reusing a key for different amounts apply only one",
       ctx do
    {:ok, _earn} = run(fn -> LedgerStore.earn(@partner, movement(ctx, :earn, 100, "earn")) end)

    results =
      concurrently(fn i ->
        LedgerStore.redeem(@partner, movement(ctx, :redeem, 5 * i, "discount-7"))
      end)

    assert [{:ok, %Transaction{} = applied}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert Enum.count(results, &(&1 == {:error, :idempotency_key_reused})) == @tasks - 1
    assert balance(ctx) == 100 - Enum.find(applied.entries, &(&1.amount > 0)).amount
    assert transaction_count(ctx, "redeem") == 1
    assert entries_sum(ctx) == 0
  end

  defp movement(ctx, type, amount, key) do
    {:ok, request} =
      MovementRequest.validate(type, %{
        wallet_id: ctx.wallet,
        currency: ctx.currency,
        amount: amount,
        idempotency_key: key
      })

    request
  end

  defp reversal(%Transaction{public_id: transaction_id}, key) do
    {:ok, request} =
      ReversalRequest.validate(%{
        transaction_id: transaction_id,
        reason: "correction",
        idempotency_key: key
      })

    request
  end

  # Runs `fun` on a connection of its own, which commits for real.
  defp run(fun), do: unboxed(fun)

  # Starts one task per operation, each on its own connection, and releases
  # them together so their transactions overlap.
  defp concurrently(fun) do
    parent = self()

    tasks =
      for i <- 1..@tasks do
        start_waiting(parent, fn -> fun.(i) end)
      end

    pids = for _task <- tasks, do: receive(do: ({:ready, pid} -> pid))
    Enum.each(pids, &send(&1, :go))
    Task.await_many(tasks, 15_000)
  end

  defp start_waiting(parent, fun) do
    Task.async(fn -> unboxed(fn -> wait_and_run(parent, fun) end) end)
  end

  defp wait_and_run(parent, fun) do
    send(parent, {:ready, self()})

    receive do
      :go -> fun.()
    end
  end

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp balance(ctx) do
    one!("SELECT balance FROM ledger.accounts WHERE wallet_id = $1 AND program_id = $2", [
      ctx.wallet_id,
      ctx.program_id
    ])
  end

  defp member_account_count(ctx) do
    one!("SELECT count(*) FROM ledger.accounts WHERE wallet_id = $1 AND program_id = $2", [
      ctx.wallet_id,
      ctx.program_id
    ])
  end

  defp transaction_count(ctx, type) do
    one!(
      "SELECT count(DISTINCT t.id) FROM ledger.transactions t " <>
        "JOIN ledger.entries e ON e.transaction_id = t.id " <>
        "JOIN ledger.accounts a ON a.id = e.account_id " <>
        "WHERE a.program_id = $1 AND t.type = $2",
      [ctx.program_id, type]
    )
  end

  defp entry_count(ctx) do
    one!(
      "SELECT count(*) FROM ledger.entries e JOIN ledger.accounts a ON a.id = e.account_id " <>
        "WHERE a.program_id = $1",
      [ctx.program_id]
    )
  end

  defp entries_sum(ctx) do
    one!(
      "SELECT coalesce(sum(e.amount), 0)::bigint FROM ledger.entries e " <>
        "JOIN ledger.accounts a ON a.id = e.account_id WHERE a.program_id = $1",
      [ctx.program_id]
    )
  end

  defp one!(sql, params) do
    unboxed(fn ->
      %{rows: [[value]]} = Repo.query!(sql, params)
      value
    end)
  end

  # Transactions and entries reject deletes by trigger, so the cleanup turns
  # triggers off for its own transaction. It needs a superuser, which the test
  # database user is locally and in CI.
  defp delete_committed_rows(ids) do
    Repo.transaction(fn ->
      Repo.query!("SET LOCAL session_replication_role = replica")

      accounts = "SELECT id FROM ledger.accounts WHERE program_id = $1"
      transactions = "SELECT transaction_id FROM ledger.entries WHERE account_id IN (#{accounts})"

      Repo.query!(
        "CREATE TEMP TABLE doomed ON COMMIT DROP AS #{transactions}",
        [ids.program_id]
      )

      Repo.query!("DELETE FROM ledger.entries WHERE transaction_id IN (SELECT * FROM doomed)")
      Repo.query!("DELETE FROM ledger.transactions WHERE id IN (SELECT * FROM doomed)")
      Repo.query!("DELETE FROM ledger.accounts WHERE program_id = $1", [ids.program_id])
      Repo.query!("DELETE FROM ledger.programs WHERE id = $1", [ids.program_id])
      Repo.query!("DELETE FROM ledger.wallets WHERE id = $1", [ids.wallet_id])

      Repo.query!("DELETE FROM members.members WHERE public_id = $1", [
        Ecto.UUID.dump!(ids.member_id)
      ])
    end)
  end
end
