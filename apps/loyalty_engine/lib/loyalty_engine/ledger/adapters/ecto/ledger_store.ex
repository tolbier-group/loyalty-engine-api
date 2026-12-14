defmodule LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore do
  @moduledoc """
  Ecto store of the ledger's movements, which implements the `PointsMover`,
  `TransactionHistory`, `LedgerReconciler`, and `ActivitySummarizer` ports. It is the only writer of
  member balances (D27).

  Each operation runs in one database transaction. It opens the member's
  account in the program when it does not exist, then inserts the transaction
  row, with `ON CONFLICT DO NOTHING` on the idempotency key, so a concurrent
  request with the same key waits for the first one and then finds it (D28).
  Only a newly inserted transaction gets its entries and changes the member
  balances, in ascending account id: a credit, or a conditional debit that
  rolls everything back when the balance does not cover it (D27). Which
  entries and balance changes a movement or a reversal makes is the domain's
  rule, `Ledger.DoubleEntry`; the store only persists and locks them. The database
  checks at commit that the entries sum to zero. Every operation acts for one
  partner and reaches only the programs whose `partner_id` is its public id:
  a transaction belongs to the program of its entries, since a movement and
  its reversal stay in one program (D45). Every transaction it returns has the
  reversed transaction and its entries loaded, each entry with its account,
  and each account with its program and wallet, so its balance is the current
  one. The reconciliation reads
  the whole ledger and changes nothing (D34). A partner's activity sums its
  system and member accounts per program with one aggregate query (D50).
  """

  @behaviour LoyaltyEngine.Ledger.Ports.ActivitySummarizer
  @behaviour LoyaltyEngine.Ledger.Ports.LedgerReconciler
  @behaviour LoyaltyEngine.Ledger.Ports.PointsMover
  @behaviour LoyaltyEngine.Ledger.Ports.TransactionHistory

  import Ecto.Query, only: [from: 2, where: 3]

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger.Account
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerQueries
  alias LoyaltyEngine.Ledger.Discrepancy
  alias LoyaltyEngine.Ledger.DoubleEntry
  alias LoyaltyEngine.Ledger.Entry
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.Ports.ActivitySummarizer
  alias LoyaltyEngine.Ledger.Ports.PointsMover
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Ledger.ReversalReason
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.Wallet

  @impl true
  @spec earn(Ecto.UUID.t(), MovementRequest.t()) ::
          {:ok, Transaction.t()} | {:error, PointsMover.earn_error()}
  def earn(partner_id, %MovementRequest{type: :earn} = request),
    do: move(partner_id, request, :issuance)

  @impl true
  @spec redeem(Ecto.UUID.t(), MovementRequest.t()) ::
          {:ok, Transaction.t()} | {:error, PointsMover.redeem_error()}
  def redeem(partner_id, %MovementRequest{type: :redeem} = request),
    do: move(partner_id, request, :redemption)

  @impl true
  @spec reverse(Ecto.UUID.t(), ReversalRequest.t()) ::
          {:ok, Transaction.t()} | {:error, PointsMover.reverse_error()}
  def reverse(partner_id, %ReversalRequest{} = request) do
    Repo.transact(fn ->
      with :ok <- known_reason(request.reason),
           {:ok, original} <- reversible(partner_id, request.transaction_id) do
        {entries, balance_changes} = DoubleEntry.reversal(original)

        original
        |> reversal_changeset(request, entries)
        |> record(balance_changes, :reversal)
        |> loaded()
      end
    end)
  end

  @loaded [:reverses, entries: [account: [:program, :wallet]]]

  @impl true
  @spec fetch_transaction(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Transaction.t()} | {:error, :not_found}
  def fetch_transaction(partner_id, public_id) do
    case Repo.one(from t in of_partner(partner_id), where: t.public_id == ^public_id) do
      nil -> {:error, :not_found}
      transaction -> {:ok, Repo.preload(transaction, @loaded)}
    end
  end

  # The partner's transactions with an entry in a member account of the
  # wallet, newest first.
  @impl true
  @spec list_transactions(Ecto.UUID.t(), Ecto.UUID.t(), Page.t()) ::
          {:ok, Page.result(Transaction.t())} | {:error, :not_found}
  def list_transactions(partner_id, public_id, page) do
    with {:ok, wallet_id} <- wallet_id(public_id) do
      query =
        from t in of_partner(partner_id),
          where:
            t.id in subquery(
              from e in Entry,
                join: a in Account,
                on: a.id == e.account_id,
                where: a.wallet_id == ^wallet_id,
                select: e.transaction_id
            )

      {:ok, newest_first_page(query, page)}
    end
  end

  @impl true
  @spec list_partner_transactions(Ecto.UUID.t(), Page.t()) :: {:ok, Page.result(Transaction.t())}
  def list_partner_transactions(partner_id, page),
    do: {:ok, partner_id |> of_partner() |> newest_first_page(page)}

  # The transactions with an entry in an account of the members' wallets, in
  # every program, newest first (D67).
  @impl true
  @spec list_member_transactions([Ecto.UUID.t()], Page.t()) ::
          {:ok, Page.result(Transaction.t())}
  def list_member_transactions(member_ids, page) do
    query =
      from t in Transaction,
        where:
          t.id in subquery(
            from e in Entry,
              join: a in Account,
              on: a.id == e.account_id,
              join: w in Wallet,
              on: w.id == a.wallet_id,
              where: w.member_id in ^member_ids,
              select: e.transaction_id
          )

    {:ok, newest_first_page(query, page)}
  end

  # A page of the transactions, newest first; the id breaks ties between
  # transactions of the same instant, so the pages are stable.
  defp newest_first_page(query, page) do
    entries =
      from(t in query,
        order_by: [desc: t.inserted_at, desc: t.id],
        limit: ^page.size,
        offset: ^Page.offset(page)
      )
      |> Repo.all()
      |> Repo.preload(@loaded)

    %{entries: entries, total: Repo.aggregate(query, :count)}
  end

  # An earn takes points from the issuance account and a redemption gives them
  # to the redemption account, and a reversal undoes either, so the sums of
  # their entries are the net points earned and redeemed.
  @impl true
  @spec totals_by_program(Ecto.UUID.t()) :: [ActivitySummarizer.program_totals()]
  def totals_by_program(partner_id) do
    LedgerQueries.program_totals()
    |> where([p], p.partner_id == ^partner_id)
    |> Repo.all()
  end

  # The transactions with an entry in an account of one of the partner's
  # programs.
  defp of_partner(partner_id) do
    from t in Transaction,
      where:
        t.id in subquery(
          from e in Entry,
            join: a in Account,
            on: a.id == e.account_id,
            join: p in Program,
            on: p.id == a.program_id,
            where: p.partner_id == ^partner_id,
            select: e.transaction_id
        )
  end

  @impl true
  @spec reconcile() :: {:ok, [Discrepancy.t()]}
  def reconcile, do: {:ok, unbalanced_transactions() ++ balance_mismatches()}

  # Sums the entries of each transaction per currency, the currency of each
  # entry being its account's program's.
  defp unbalanced_transactions do
    from(e in Entry,
      join: t in Transaction,
      on: t.id == e.transaction_id,
      join: a in Account,
      on: a.id == e.account_id,
      join: p in Program,
      on: p.id == a.program_id,
      group_by: [t.id, t.public_id, p.currency],
      having: sum(e.amount) != 0,
      order_by: [t.id, p.currency],
      select: %Discrepancy{
        kind: :unbalanced_transaction,
        subject_id: t.public_id,
        currency: p.currency,
        expected: 0,
        actual: type(sum(e.amount), :integer)
      }
    )
    |> Repo.all()
  end

  # Compares each member balance with the sum of its entries.
  defp balance_mismatches do
    from(a in Account,
      join: p in Program,
      on: p.id == a.program_id,
      left_join: e in Entry,
      on: e.account_id == a.id,
      where: a.kind == :member,
      group_by: [a.id, p.currency],
      having: a.balance != coalesce(sum(e.amount), 0),
      order_by: a.id,
      select: %Discrepancy{
        kind: :balance_mismatch,
        subject_id: a.public_id,
        currency: p.currency,
        expected: type(coalesce(sum(e.amount), 0), :integer),
        actual: a.balance
      }
    )
    |> Repo.all()
  end

  # `DoubleEntry` decides the entries and balance changes; the store finds
  # the accounts, persists them, and locks the balances.
  defp move(partner_id, request, system_kind) do
    Repo.transact(fn ->
      with {:ok, wallet_id} <- movement_wallet_id(request.wallet_id),
           {:ok, program_id, system_account_id} <-
             program_with_account(partner_id, request.currency, system_kind) do
        request
        |> record_movement(wallet_id, program_id, system_account_id)
        |> loaded()
      end
    end)
  end

  # The result with the graph of its transaction, unless it is rejected.
  defp loaded({:ok, transaction}), do: {:ok, Repo.preload(transaction, @loaded)}
  defp loaded({:error, _reason} = error), do: error

  defp record_movement(request, wallet_id, program_id, system_account_id) do
    member_account_id = open_member_account(wallet_id, program_id)

    {entries, balance_changes} =
      DoubleEntry.movement(request, system_account_id, member_account_id)

    request
    |> movement_changeset(entries)
    |> record(balance_changes, :movement)
  end

  defp movement_wallet_id(public_id) do
    with {:error, :not_found} <- wallet_id(public_id), do: {:error, :wallet_not_found}
  end

  defp wallet_id(public_id) do
    case Repo.one(from w in Wallet, where: w.public_id == ^public_id, select: w.id) do
      nil -> {:error, :not_found}
      id -> {:ok, id}
    end
  end

  # A program has its system accounts from its creation; one without the
  # account an operation needs is a broken setup, so it raises.
  defp program_with_account(partner_id, currency, kind) do
    query =
      from p in Program,
        where: p.currency == ^currency and p.partner_id == ^partner_id,
        left_join: a in Account,
        on: a.program_id == p.id and a.kind == ^kind,
        select: {p.id, a.id}

    case Repo.one(query) do
      nil -> {:error, :program_not_found}
      {program_id, account_id} when is_integer(account_id) -> {:ok, program_id, account_id}
    end
  end

  # Opens the account on the member's first movement in the program; a failed
  # movement rolls the opening back. A concurrent opening waits on the unique
  # index and then reuses the row.
  defp open_member_account(wallet_id, program_id) do
    Repo.insert!(
      %Account{kind: :member, wallet_id: wallet_id, program_id: program_id, balance: 0},
      on_conflict: :nothing,
      conflict_target: {:unsafe_fragment, "(wallet_id, program_id) WHERE wallet_id IS NOT NULL"}
    )

    Repo.one!(
      from a in Account,
        where: a.wallet_id == ^wallet_id and a.program_id == ^program_id,
        select: a.id
    )
  end

  defp movement_changeset(request, entries) do
    Transaction.record_changeset(%{
      type: request.type,
      external_reference: request.external_reference,
      idempotency_key: request.idempotency_key,
      request_fingerprint: request.request_fingerprint,
      acted_by_user_id: request.acted_by_user_id,
      acted_by_api_key_id: request.acted_by_api_key_id,
      entries: entries
    })
  end

  defp known_reason(code) do
    if Repo.get(ReversalReason, code), do: :ok, else: {:error, :unknown_reason}
  end

  defp reversible(partner_id, public_id) do
    query =
      from t in of_partner(partner_id),
        where: t.public_id == ^public_id,
        preload: [entries: [account: :program]]

    case Repo.one(query) do
      nil -> {:error, :transaction_not_found}
      %Transaction{type: :reversal} -> {:error, :not_reversible}
      original -> {:ok, original}
    end
  end

  defp reversal_changeset(original, request, entries) do
    Transaction.record_changeset(%{
      type: :reversal,
      reverses_id: original.id,
      reason: request.reason,
      external_reference: request.external_reference,
      idempotency_key: request.idempotency_key,
      request_fingerprint: request.request_fingerprint,
      acted_by_user_id: request.acted_by_user_id,
      acted_by_api_key_id: request.acted_by_api_key_id,
      entries: entries
    })
  end

  # Inserts the transaction, its entries, and the balance changes, each a
  # member account id and an amount, or returns
  # the transaction already recorded under the key. The domain validated the
  # request, so an invalid changeset is a bug and raises. A movement conflicts
  # only on its key; a reversal also on the reversed transaction, which tells
  # an already reversed transaction from a retry.
  defp record(changeset, balance_changes, kind) do
    entries = Ecto.Changeset.get_assoc(changeset, :entries)

    inserted =
      changeset
      |> Ecto.Changeset.delete_change(:entries)
      |> Repo.insert!(on_conflict: :nothing, conflict_target: conflict_target(kind))

    case inserted do
      %Transaction{id: nil} -> recorded(changeset)
      %Transaction{} = transaction -> record_entries(transaction, entries, balance_changes)
    end
  end

  # ON CONFLICT without a target covers both unique indexes of a reversal.
  defp conflict_target(:movement), do: :idempotency_key
  defp conflict_target(:reversal), do: []

  defp record_entries(transaction, entries, balance_changes) do
    rows =
      for %{changes: entry} <- entries do
        %{
          transaction_id: transaction.id,
          account_id: entry.account_id,
          amount: entry.amount,
          inserted_at: transaction.inserted_at
        }
      end

    Repo.insert_all(Entry, rows)

    with :ok <- change_balances(balance_changes), do: {:ok, transaction}
  end

  defp recorded(changeset) do
    key = Ecto.Changeset.get_field(changeset, :idempotency_key)

    case Repo.get_by(Transaction, idempotency_key: key) do
      nil ->
        {:error, :already_reversed}

      transaction ->
        if transaction.request_fingerprint ==
             Ecto.Changeset.get_field(changeset, :request_fingerprint),
           do: {:ok, transaction},
           else: {:error, :idempotency_key_reused}
    end
  end

  # Updates the member balances in ascending account id, so two operations
  # never wait for each other in a cycle (D27).
  defp change_balances(changes) do
    changes
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn {account_id, amount}, :ok ->
      case change_balance(account_id, amount) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp change_balance(account_id, amount) when amount > 0 do
    {1, _} = update_balance(from(a in Account, where: a.id == ^account_id), amount)
    :ok
  end

  # One conditional update checks and applies the debit, and locks the row
  # until the commit, so concurrent debits never overdraw it (D27).
  defp change_balance(account_id, amount) do
    debit = -amount
    query = from a in Account, where: a.id == ^account_id and a.balance >= ^debit

    case update_balance(query, amount) do
      {1, _} -> :ok
      {0, _} -> {:error, :insufficient_balance}
    end
  end

  defp update_balance(query, amount) do
    Repo.update_all(query, inc: [balance: amount], set: [updated_at: DateTime.utc_now()])
  end
end
