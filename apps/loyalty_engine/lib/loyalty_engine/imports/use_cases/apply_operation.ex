defmodule LoyaltyEngine.Imports.UseCases.ApplyOperation do
  @moduledoc """
  Use case that applies an operation of an import, an earn or a redemption,
  through the `Ledger` facade (D68): as the actor that uploaded the file, and
  without notifying the movement. Its idempotency key comes from the partner
  and its `operationId`, so applying it again, or uploading it again, gives
  its first transaction and moves nothing.
  """

  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Outcome
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Members

  # An import notifies no movement.
  @opts [notify: false]

  # The fields of a movement, in the order their errors are reported.
  @fields [:currency, :amount, :external_reference]

  @rejections [:program_not_found, :idempotency_key_reused, :insufficient_balance]

  @doc "Applies the row's operation. Raises on an error that is not the operation's."
  @spec call(Row.t()) :: Outcome.t()
  def call(%Row{record: :operation, import: %Import{partner_id: partner_id}} = row) do
    case Members.fetch_member_by_reference(partner_id, row.customer_reference) do
      {:ok, enrolment} -> row |> move(wallet_id(enrolment.member)) |> outcome()
      {:error, :not_found} -> {:failed, "unknown_customer"}
    end
  end

  # Every member has a wallet, opened with them.
  defp wallet_id(%{public_id: member_id}) do
    {:ok, wallet_id} = Ledger.fetch_wallet_id(member_id)
    wallet_id
  end

  defp move(%Row{import: import, data: data}, wallet_id) do
    attrs = %{
      wallet_id: wallet_id,
      currency: data["currency"],
      amount: data["amount"],
      external_reference: data["external_reference"],
      idempotency_key: "import:#{import.partner_id}:#{data["operation_id"]}"
    }

    move(data["type"], import.partner_id, attrs, Import.actor(import))
  end

  defp move("earn", partner_id, attrs, actor),
    do: Ledger.earn_points(partner_id, attrs, actor, @opts)

  defp move("redeem", partner_id, attrs, actor),
    do: Ledger.redeem_points(partner_id, attrs, actor, @opts)

  defp outcome({:ok, %Transaction{public_id: id}}), do: {:applied, id}
  defp outcome({:error, {:invalid, errors}}), do: Outcome.invalid(errors, @fields)
  defp outcome({:error, reason}) when reason in @rejections, do: {:failed, to_string(reason)}
end
