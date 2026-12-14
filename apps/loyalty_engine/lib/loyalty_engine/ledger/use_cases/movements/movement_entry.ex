defmodule LoyaltyEngine.Ledger.UseCases.Movements.MovementEntry do
  @moduledoc """
  The audit entry of a movement (D57, D58): the partner, the transaction as
  its subject, and the details of the member account's entry, its member,
  signed amount, currency, and program, with the transaction it reverses.
  The member's email comes through the `member_lookup` configured for
  `LoyaltyEngine.Ledger`.
  """

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Ledger.Ports.MemberLookup
  alias LoyaltyEngine.Ledger.Transaction

  @typedoc "An audit entry: the partner, the subject, and the details."
  @type t :: {Ecto.UUID.t(), {:transaction, Ecto.UUID.t()}, Entry.details()}

  @doc """
  The entry of the transaction, loaded with its entries' accounts, their
  programs and wallets, and the transaction it reverses.
  """
  @spec of(Ecto.UUID.t(), Transaction.t()) :: t()
  def of(partner_id, %Transaction{} = transaction) do
    %{account: account, amount: amount} = Enum.find(transaction.entries, & &1.account.wallet)
    member_id = account.wallet.member_id
    {:ok, email} = member_lookup().fetch_member_email(member_id)

    details =
      put_reversed(
        %{
          member: %{id: member_id, email: email},
          amount: amount,
          currency: account.program.currency,
          program: account.program.name
        },
        transaction.reverses
      )

    {partner_id, {:transaction, transaction.public_id}, details}
  end

  defp put_reversed(details, nil), do: details

  defp put_reversed(details, reversed),
    do: Map.put(details, :reversed_transaction_id, reversed.public_id)

  @spec member_lookup() :: MemberLookup.t()
  defp member_lookup, do: Config.fetch!(LoyaltyEngine.Ledger, :member_lookup)
end
