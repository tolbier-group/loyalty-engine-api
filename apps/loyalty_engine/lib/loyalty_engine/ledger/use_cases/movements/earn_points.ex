defmodule LoyaltyEngine.Ledger.UseCases.Movements.EarnPoints do
  @moduledoc """
  Use case that earns points for a member's wallet in a program. It validates
  the request and leaves the atomic, idempotent movement to the store (D27,
  D28, D30). The whole use case runs as the change that records the actor's
  `points_earned` in the audit log (D57); a retry records nothing new.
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

  @typedoc "Why an earn fails."
  @type error :: {:invalid, MovementRequest.errors()} | PointsMover.earn_error()

  @doc "Earns through the `points_mover` configured for `LoyaltyEngine.Ledger`."
  @spec call(Ecto.UUID.t(), term(), Actor.t(), NotifiedMovement.opts()) ::
          {:ok, Transaction.t()} | {:error, error()}
  def call(partner_id, attrs, actor, opts \\ []) do
    Audit.record_with(
      :points_earned,
      actor,
      fn -> earn(partner_id, attrs, actor, opts) end,
      &MovementEntry.of(partner_id, &1)
    )
  end

  defp earn(partner_id, attrs, actor, opts) do
    with {:ok, request} <- RequestFields.put_actor(MovementRequest.parse(:earn, attrs), actor) do
      NotifiedMovement.run(
        partner_id,
        fn -> points_mover().earn(partner_id, request) end,
        opts
      )
    end
  end

  @spec points_mover() :: PointsMover.t()
  defp points_mover, do: Config.fetch!(LoyaltyEngine.Ledger, :points_mover)
end
