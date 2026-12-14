defmodule LoyaltyEngine.Ledger.UseCases.Movements.NotifiedMovement do
  @moduledoc """
  Runs a movement and its notification in one database transaction (D62):
  a rejected movement notifies nothing, and a notification that fails rolls
  the movement back. A movement that is not to be notified, such as an
  import's (D68), only runs.
  """

  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.Transaction, as: DatabaseTransaction
  alias LoyaltyEngine.Ledger.Ports.MovementNotifier
  alias LoyaltyEngine.Ledger.Transaction

  @typedoc "Options of a movement: whether to notify it, `true` by default."
  @type opts :: [{:notify, boolean()}]

  @doc "Moves through `move` and notifies the partner's movement it returns."
  @spec run(Ecto.UUID.t(), (-> {:ok, Transaction.t()} | {:error, reason}), opts()) ::
          {:ok, Transaction.t()} | {:error, reason}
        when reason: term()
  def run(partner_id, move, opts \\ []) do
    if Keyword.get(opts, :notify, true),
      do: DatabaseTransaction.run(fn -> move_and_notify(partner_id, move) end),
      else: move.()
  end

  defp move_and_notify(partner_id, move) do
    with {:ok, transaction} <- move.() do
      :ok = movement_notifier().notify(partner_id, transaction)
      {:ok, transaction}
    end
  end

  @spec movement_notifier() :: MovementNotifier.t()
  defp movement_notifier, do: Config.fetch!(LoyaltyEngine.Ledger, :movement_notifier)
end
