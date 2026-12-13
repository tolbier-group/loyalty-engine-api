defmodule LoyaltyEngine.Imports.Ports.RowArrivals do
  @moduledoc """
  Outbound port of `Imports.PipelineSupervisor` (D68): a process that sends
  `:rows_pending` to the producers of the pipeline when an import's rows are
  stored, so they read them at once instead of at their next poll.

  A lost message only delays the rows until that poll.
  """

  @typedoc "A module that implements this port."
  @type t :: module()

  @doc "The child that tells the producers of the given pipeline."
  @callback child_spec(pipeline :: Broadway.name()) :: Supervisor.child_spec()
end
