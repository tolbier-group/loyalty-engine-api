defmodule LoyaltyEngine.Ledger.UseCases.Movements.RedeemPoints do
  @moduledoc """
  Use case that redeems points of a member's wallet in a program. It validates
  the request and leaves the atomic, idempotent debit to the store, which
  rejects it when the balance does not cover it (D27, D28, D31). The whole use
  case runs as the change that records the actor's `points_redeemed` in the
  audit log (D57); a retry records nothing new.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.Ports.PointsMover
  alias LoyaltyEngine.Ledger.RequestFields
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.UseCases.Movements.MovementEntry
  alias LoyaltyEngine.Ledger.UseCases.Movements.NotifiedMovement

  @typedoc "Why a redemption fails."
  @type error :: {:invalid, MovementRequest.errors()} | PointsMover.redeem_error()

  @doc "Redeems through the `points_mover` configured for `LoyaltyEngine.Ledger`."
  @spec call(Ecto.UUID.t(), term(), Actor.t(), NotifiedMovement.opts()) ::
          {:ok, Transaction.t()} | {:error, error()}
  def call(partner_id, attrs, actor, opts \\ []) do
    Audit.record_with(
      :points_redeemed,
      actor,
      fn -> redeem(partner_id, attrs, actor, opts) end,
      &MovementEntry.of(partner_id, &1)
    )
  end

  defp redeem(partner_id, attrs, actor, opts) do
    with {:ok, request} <- RequestFields.put_actor(MovementRequest.parse(:redeem, attrs), actor) do
      NotifiedMovement.run(
        partner_id,
        fn -> points_mover().redeem(partner_id, request) end,
        opts
      )
    end
  end

  @spec points_mover() :: PointsMover.t()
  defp points_mover, do: Config.fetch!(LoyaltyEngine.Ledger, :points_mover)
end
