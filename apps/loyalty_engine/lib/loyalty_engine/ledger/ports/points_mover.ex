defmodule LoyaltyEngine.Ledger.Ports.PointsMover do
  @moduledoc """
  Outbound port of the use cases that move points (D27, D28, D32): it earns,
  redeems, and reverses, each in its own database transaction.

  - `earn/3` opens the member's account in the program when it does not
    exist, records an `:earn` transaction with an entry out of the program's
    issuance account and one into the member account, and adds the amount to
    the member account's balance: all of it, or nothing.
  - `redeem/3` records a `:redeem` transaction with an entry out of the
    member's account and one into the program's redemption account, and
    subtracts the amount with one conditional update, only where the balance
    covers it; otherwise nothing is stored and it returns
    `{:error, :insufficient_balance}`.
  - `reverse/2` records a `:reversal` that refers to the original and gives a
    reason, with the original's entries with opposite signs, and changes the
    member balances in ascending account id: a credit, or a conditional debit
    that rejects the reversal when the points were already spent. The original
    never changes; a transaction is reversed at most once, and a reversal is
    not reversible.

  Each records its transaction under its idempotency key first; when the key
  already exists, nothing is written, and the stored transaction is returned
  if its fingerprint matches.
  """

  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction

  @typedoc "A module that implements this port."
  @type t :: module()

  @typedoc "Why an earn fails."
  @type earn_error :: :wallet_not_found | :program_not_found | :idempotency_key_reused

  @typedoc "Why a redemption fails."
  @type redeem_error ::
          :wallet_not_found | :program_not_found | :idempotency_key_reused | :insufficient_balance

  @typedoc "Why a reversal fails."
  @type reverse_error ::
          :transaction_not_found
          | :unknown_reason
          | :not_reversible
          | :already_reversed
          | :idempotency_key_reused
          | :insufficient_balance

  @doc """
  Earns points in the partner's program of the request's currency, or
  returns `{:error, :program_not_found}` when the partner has none. It returns
  the transaction already earned under the key, or earns.
  """
  @callback earn(Ecto.UUID.t(), MovementRequest.t()) ::
              {:ok, Transaction.t()} | {:error, earn_error()}

  @doc "Redeems points, or returns the transaction already redeemed under the key."
  @callback redeem(Ecto.UUID.t(), MovementRequest.t()) ::
              {:ok, Transaction.t()} | {:error, redeem_error()}

  @doc "Reverses a transaction, or returns the reversal already recorded under the key."
  @callback reverse(Ecto.UUID.t(), ReversalRequest.t()) ::
              {:ok, Transaction.t()} | {:error, reverse_error()}
end
