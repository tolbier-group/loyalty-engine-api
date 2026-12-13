defmodule LoyaltyEngine.Imports.PipelineSupervisor do
  @moduledoc """
  Supervises `Imports.Pipeline`, the process that tells its producer when
  rows are stored (`RowArrivals`), and its watchdog: when any of them dies,
  all of it stops and starts again, and reads the rows still pending in their
  order (D68).
  """

  use Supervisor

  alias LoyaltyEngine.Imports.Pipeline
  alias LoyaltyEngine.Imports.Pipeline.Watchdog
  alias LoyaltyEngine.Infrastructure.Config

  @doc "Starts the pipeline, with its options, what wakes it, and its watchdog."
  @spec start_link([Pipeline.option()]) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  @spec init([Pipeline.option()]) ::
          {:ok, {Supervisor.sup_flags(), [Supervisor.child_spec()]}}
  def init(opts) do
    Supervisor.init([{row_arrivals(), Pipeline}, {Pipeline, opts}, {Watchdog, Pipeline}],
      strategy: :one_for_all
    )
  end

  @spec row_arrivals() :: LoyaltyEngine.Imports.Ports.RowArrivals.t()
  defp row_arrivals, do: Config.fetch!(LoyaltyEngine.Imports, :row_arrivals)
end
