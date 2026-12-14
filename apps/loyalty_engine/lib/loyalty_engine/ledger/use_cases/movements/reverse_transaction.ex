defmodule LoyaltyEngine.Ledger.UseCases.Movements.ReverseTransaction do
  @moduledoc """
  Use case that reverses an earn or a redemption with a compensating
  transaction. It validates the request and leaves the atomic, idempotent
  reversal to the store (D27, D28, D32). The whole use case runs as the
  change that records the actor's `transaction_reversed` in the audit log
  (D57); a retry records nothing new.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Ledger.Ports.PointsMover
  alias LoyaltyEngine.Ledger.RequestFields
  alias LoyaltyEngine.Ledger.ReversalRequest
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.UseCases.Movements.MovementEntry
  alias LoyaltyEngine.Ledger.UseCases.Movements.NotifiedMovement

  @typedoc "Why a reversal fails."
  @type error :: {:invalid, ReversalRequest.errors()} | PointsMover.reverse_error()

  @doc "Reverses through the `points_mover` configured for `LoyaltyEngine.Ledger`."
  @spec call(Ecto.UUID.t(), term(), Actor.t()) :: {:ok, Transaction.t()} | {:error, error()}
  def call(partner_id, attrs, actor) do
    Audit.record_with(
      :transaction_reversed,
      actor,
      fn -> reverse(partner_id, attrs, actor) end,
      &MovementEntry.of(partner_id, &1)
    )
  end

  defp reverse(partner_id, attrs, actor) do
    with {:ok, request} <- RequestFields.put_actor(ReversalRequest.parse(attrs), actor) do
      NotifiedMovement.run(partner_id, fn -> points_mover().reverse(partner_id, request) end)
    end
  end

  @spec points_mover() :: PointsMover.t()
  defp points_mover, do: Config.fetch!(LoyaltyEngine.Ledger, :points_mover)
end
