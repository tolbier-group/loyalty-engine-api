defmodule LoyaltyEngine.Ledger do
  @moduledoc """
  Public facade of the ledger context, which owns the partners' programs,
  the members' wallets, and their points movements.

  Every operation but opening a wallet, looking up its id, and the
  reconciliation acts for one partner, given first by its public id (D45). It reaches only the partner's
  programs: a currency, a transaction, or an account of another partner's
  program is not found, and a wallet shows only the accounts of the partner's
  programs.
  """

  # Ledger depends on no other context but Audit, which records its movements.
  use Boundary,
    deps: [LoyaltyEngine.Audit, LoyaltyEngine.Infrastructure],
    exports: [
      Discrepancy,
      MemberMovement,
      Program,
      Transaction,
      Wallet,
      Ports.MemberLookup,
      Ports.MovementNotifier
    ]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Ledger.Discrepancy
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.Ports.ActivitySummarizer
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.UseCases.Activity.SummarizeActivity
  alias LoyaltyEngine.Ledger.UseCases.Movements.EarnPoints
  alias LoyaltyEngine.Ledger.UseCases.Movements.NotifiedMovement
  alias LoyaltyEngine.Ledger.UseCases.Movements.RedeemPoints
  alias LoyaltyEngine.Ledger.UseCases.Movements.ReverseTransaction
  alias LoyaltyEngine.Ledger.UseCases.Overview.BrowseLedger
  alias LoyaltyEngine.Ledger.UseCases.Programs.CreateProgram
  alias LoyaltyEngine.Ledger.UseCases.Programs.ListPrograms
  alias LoyaltyEngine.Ledger.UseCases.Reconciliation.ReconcileLedger
  alias LoyaltyEngine.Ledger.UseCases.Transactions.FetchTransaction
  alias LoyaltyEngine.Ledger.UseCases.Transactions.ListMemberTransactions
  alias LoyaltyEngine.Ledger.UseCases.Transactions.ListPartnerTransactions
  alias LoyaltyEngine.Ledger.UseCases.Transactions.ListTransactions
  alias LoyaltyEngine.Ledger.UseCases.Wallets.FetchWallet
  alias LoyaltyEngine.Ledger.UseCases.Wallets.FetchWalletId
  alias LoyaltyEngine.Ledger.UseCases.Wallets.ListWallets
  alias LoyaltyEngine.Ledger.UseCases.Wallets.ListWalletsByMembers
  alias LoyaltyEngine.Ledger.UseCases.Wallets.OpenWallet
  alias LoyaltyEngine.Ledger.Wallet

  @typedoc "A partner's public id, which scopes an operation to its programs."
  @type partner_id :: Ecto.UUID.t()

  @typedoc "Options of an earn or a redemption."
  @type movement_opts :: NotifiedMovement.opts()

  @typedoc "The programs of a page, their total number, and the page."
  @type program_listing :: ListPrograms.listing()

  @typedoc "The transactions of a page, their total number, the page, and the wallet."
  @type transaction_listing :: ListTransactions.listing()

  @typedoc "The transactions of a page of the partner's, their total number, and the page."
  @type partner_transaction_listing :: ListPartnerTransactions.listing()

  @typedoc "A page of members' movements, their total, and the page."
  @type member_transaction_listing :: ListMemberTransactions.listing()

  @typedoc "The wallets of a page, their total number, and the page."
  @type wallet_listing :: ListWallets.listing()

  @doc """
  Opens the wallet of the member with the given public id. It joins the
  caller's transaction when there is one.
  """
  @spec open_wallet(Wallet.member_id()) :: {:ok, Wallet.t()} | {:error, :wallet_exists}
  defdelegate open_wallet(member_id), to: OpenWallet, as: :call

  @doc """
  Earns points for a wallet in the program of the given currency, with the
  attributes `:wallet_id`, `:currency`, `:amount`, `:idempotency_key`, and an
  optional `:external_reference`. It records the transaction, its entries,
  and the balance together, or nothing. A retry with the same key and request
  returns the original transaction and earns nothing (D28). The transaction
  records the `actor` that earned the points (D52), and the audit log the
  actor's `points_earned` (D57). The movement is notified, as to the
  partner's webhooks, unless `notify: false`.
  """
  @spec earn_points(partner_id(), term(), Actor.t(), movement_opts()) ::
          {:ok, Transaction.t()} | {:error, EarnPoints.error()}
  defdelegate earn_points(partner_id, attrs, actor, opts \\ []),
    to: EarnPoints,
    as: :call

  @doc """
  Redeems points of a wallet in the program of the given currency, with the
  same attributes as `earn_points/4`. It records the transaction, its entries,
  and the debit together, or nothing; it returns
  `{:error, :insufficient_balance}` when the balance does not cover the amount,
  and never makes it negative. A retry with the same key and request returns
  the original transaction and redeems nothing (D28). It is recorded as
  `points_redeemed`, and notified with the same options, as an earn.
  """
  @spec redeem_points(partner_id(), term(), Actor.t(), movement_opts()) ::
          {:ok, Transaction.t()} | {:error, RedeemPoints.error()}
  defdelegate redeem_points(partner_id, attrs, actor, opts \\ []),
    to: RedeemPoints,
    as: :call

  @doc """
  Reverses an earn or a redemption with a compensating transaction, with the
  attributes `:transaction_id`, the public id of the original, `:reason`, the
  code of a reversal reason, `:idempotency_key`, and an optional
  `:external_reference`. The original is never changed, and a transaction is
  reversed at most once. Reversing an earn whose points were already spent
  returns `{:error, :insufficient_balance}`. The audit log records the
  actor's `transaction_reversed`.
  """
  @spec reverse_transaction(partner_id(), term(), Actor.t()) ::
          {:ok, Transaction.t()} | {:error, ReverseTransaction.error()}
  defdelegate reverse_transaction(partner_id, attrs, actor),
    to: ReverseTransaction,
    as: :call

  @doc """
  Reconciles the whole ledger: checks that the entries of every transaction
  sum to zero per currency, and that every member balance equals the sum of
  its entries. It returns the discrepancies found, `[]` when the ledger
  reconciles, and never corrects anything (D34).
  """
  @spec reconcile() :: {:ok, [Discrepancy.t()]}
  defdelegate reconcile(), to: ReconcileLedger, as: :call

  @doc """
  Fetches a transaction by public id, with its entries and their accounts, or
  returns `{:error, :not_found}`. The balances of the accounts are the current
  ones.
  """
  @spec fetch_transaction(partner_id(), term()) :: {:ok, Transaction.t()} | {:error, :not_found}
  defdelegate fetch_transaction(partner_id, public_id), to: FetchTransaction, as: :call

  @doc """
  Lists the transaction history of the wallet with the given public id, newest
  first, one page at a time, each transaction loaded as in
  `fetch_transaction/1`. The page has optional `:number` and `:size` values
  (D18); invalid ones return `{:error, :invalid_page}`. An unknown wallet, or
  an id that is not a UUID, returns `{:error, :not_found}`.
  """
  @spec list_transactions(partner_id(), term(), term()) ::
          {:ok, transaction_listing()} | {:error, :invalid_page | :not_found}
  defdelegate list_transactions(partner_id, wallet_id, page_attrs),
    to: ListTransactions,
    as: :call

  @doc """
  Lists every transaction of the partner, newest first, one page at a time,
  each loaded as in `fetch_transaction/1`. Invalid page values return
  `{:error, :invalid_page}` (D18).
  """
  @spec list_partner_transactions(partner_id(), term()) ::
          {:ok, partner_transaction_listing()} | {:error, :invalid_page}
  defdelegate list_partner_transactions(partner_id, page_attrs),
    to: ListPartnerTransactions,
    as: :call

  @doc """
  Lists the transactions of the members with the public ids in every
  partner's program, newest first, one page at a time, for the members
  themselves (D67): each as a `MemberMovement`, with the points it moved for
  them, signed, and its program. Invalid page values return
  `{:error, :invalid_page}` (D18).
  """
  @spec list_member_transactions([Wallet.member_id()], term()) ::
          {:ok, member_transaction_listing()} | {:error, :invalid_page}
  defdelegate list_member_transactions(member_ids, page_attrs),
    to: ListMemberTransactions,
    as: :call

  @doc "The largest amount of one earn or redemption (step 6.16)."
  @spec max_amount() :: pos_integer()
  defdelegate max_amount(), to: MovementRequest

  @doc "Fetches a wallet by public id, or returns `{:error, :not_found}`."
  @spec fetch_wallet(partner_id(), term()) :: {:ok, Wallet.t()} | {:error, :not_found}
  defdelegate fetch_wallet(partner_id, public_id), to: FetchWallet, as: :call

  @doc """
  Looks up the public id of the wallet of the member with the given public id,
  or returns `{:error, :not_found}`. It loads neither the wallet nor its
  accounts.
  """
  @spec fetch_wallet_id(Wallet.member_id()) :: {:ok, Ecto.UUID.t()} | {:error, :not_found}
  defdelegate fetch_wallet_id(member_id), to: FetchWalletId, as: :call

  @doc """
  Lists the wallets of the member with the given public id, one page at a
  time. The page has optional `:number` and `:size` values (D18); invalid ones
  return `{:error, :invalid_page}`. An id that is not a UUID returns
  `{:error, :not_found}`; an unknown member has no wallets.
  """
  @spec list_wallets(partner_id(), term(), term()) ::
          {:ok, wallet_listing()} | {:error, :invalid_page | :not_found}
  defdelegate list_wallets(partner_id, member_id, page_attrs), to: ListWallets, as: :call

  @doc """
  Returns the wallets of each of the members with the given public ids, with
  one lookup. A member without wallets maps to `[]`.
  """
  @spec list_wallets_by_members(partner_id(), [Wallet.member_id()]) ::
          ListWalletsByMembers.wallets_by_member()
  defdelegate list_wallets_by_members(partner_id, member_ids),
    to: ListWalletsByMembers,
    as: :call

  @doc """
  Creates a program of the partner with its system accounts, from a `:name`
  and a `:currency` code unique on the platform. Returns
  `{:error, {:invalid, errors}}`, `{:error, :currency_taken}`, or
  `{:error, :partner_not_found}` for an id that is not a UUID.
  """
  @spec create_program(term(), term()) :: {:ok, Program.t()} | {:error, CreateProgram.error()}
  defdelegate create_program(partner_id, attrs), to: CreateProgram, as: :call

  @doc """
  Lists the partner's programs one page at a time, in a stable order by
  insertion. The page has optional `:number` and `:size` values (D18); invalid
  ones return `{:error, :invalid_page}`.
  """
  @spec list_programs(partner_id(), term()) :: {:ok, program_listing()} | {:error, :invalid_page}
  defdelegate list_programs(partner_id, page_attrs), to: ListPrograms, as: :call

  @doc """
  Summarizes the partner's activity for its dashboard (D50): the net points
  earned, redeemed, and outstanding of each program, and the 10 latest
  transactions, newest first.
  """
  @spec summarize_activity(partner_id()) :: SummarizeActivity.summary()
  defdelegate summarize_activity(partner_id), to: SummarizeActivity, as: :call

  @doc """
  The net points earned, redeemed, and outstanding of every program of every
  partner, for the operator's platform summary (D53).
  """
  @spec summarize_platform() :: [ActivitySummarizer.program_totals()]
  defdelegate summarize_platform, to: BrowseLedger, as: :platform_totals

  @doc "The programs of each given partner, `[]` for one without any, for the operator (D49)."
  @spec list_programs_by_partners([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => [Program.t()]}
  defdelegate list_programs_by_partners(partner_ids), to: BrowseLedger, as: :programs_by_partners

  @doc """
  The wallets of each given member with the accounts of every partner's
  programs, `[]` for a member without any, for the operator (D49) and the
  members themselves (D67).
  """
  @spec list_wallets_in_every_program([Wallet.member_id()]) ::
          %{Wallet.member_id() => [Wallet.t()]}
  defdelegate list_wallets_in_every_program(member_ids), to: BrowseLedger, as: :wallets_by_members
end
