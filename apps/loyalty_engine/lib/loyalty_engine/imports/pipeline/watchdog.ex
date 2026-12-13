defmodule LoyaltyEngine.Imports.Pipeline.Watchdog do
  @moduledoc """
  Stops when any stage of `Imports.Pipeline` dies, so that their supervisor
  starts the whole pipeline again (D68). Broadway starts again some of the
  stages by themselves, but the rows that the dead one had are lost to the
  producer, which takes them as in flight, and a new producer sends again those
  that the other stages still have.
  """

  use GenServer

  @doc "Starts the watchdog of a pipeline that has started."
  @spec start_link(Broadway.name()) :: GenServer.on_start()
  def start_link(pipeline), do: GenServer.start_link(__MODULE__, pipeline)

  @impl true
  @spec init(Broadway.name()) :: {:ok, Broadway.name()}
  def init(pipeline) do
    for name <- stages(pipeline), do: Process.monitor(name)
    {:ok, pipeline}
  end

  # A stage that was already dead is down at once.
  @impl true
  @spec handle_info({:DOWN, reference(), :process, term(), term()}, Broadway.name()) ::
          {:stop, term(), Broadway.name()}
  def handle_info({:DOWN, _reference, :process, stage, reason}, pipeline),
    do: {:stop, {:stage_down, stage, reason}, pipeline}

  # The registered names of the stages, as `Broadway.topology/1` documents them.
  defp stages(pipeline) do
    for {_kind, groups} <- Broadway.topology(pipeline),
        group <- groups,
        name <- names(group),
        do: name
  end

  defp names(%{batcher_name: batcher} = group),
    do: [batcher | group |> Map.delete(:batcher_name) |> names()]

  # The atoms are the stages' registered names, which Broadway already created
  # from the pipeline's fixed topology: their number is bounded.
  # sobelow_skip ["DOS.BinToAtom"]
  defp names(%{name: name, concurrency: concurrency}),
    do: for(index <- 0..(concurrency - 1), do: :"#{name}_#{index}")
end
