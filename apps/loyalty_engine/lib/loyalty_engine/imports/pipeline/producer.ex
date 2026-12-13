defmodule LoyaltyEngine.Imports.Pipeline.Producer do
  @moduledoc """
  GenStage producer of `Imports.Pipeline` (D68): it reads the pending rows
  that the processors demand. When there are not enough, it reads again as
  soon as an import's rows are stored (`:rows_pending`) or some of its own
  rows are acknowledged, which can release the operations that waited for
  their customers, and otherwise after a slow poll, for a lost notification or
  an unavailable database.

  It is also the rows' acknowledger: it remembers the rows in the pipeline,
  which are still pending in the database, so as not to emit them twice.
  """

  use GenStage

  @behaviour Broadway.Producer
  @behaviour Broadway.Acknowledger

  alias Broadway.Message
  alias LoyaltyEngine.Imports.Ports.RowQueue
  alias LoyaltyEngine.Infrastructure.Config

  @typep state :: %{
           poll_interval: pos_integer(),
           demand: non_neg_integer(),
           in_flight: MapSet.t(pos_integer()),
           timer: reference() | nil,
           draining?: boolean()
         }

  @typep result :: {:noreply, [Message.t()], state()}

  @impl GenStage
  @spec init(keyword()) :: {:producer, state()}
  def init(opts) do
    {:producer,
     %{
       poll_interval: Keyword.fetch!(opts, :poll_interval),
       demand: 0,
       in_flight: MapSet.new(),
       timer: nil,
       draining?: false
     }}
  end

  @impl GenStage
  @spec handle_demand(pos_integer(), state()) :: result()
  def handle_demand(demand, state), do: emit(%{state | demand: state.demand + demand})

  @impl GenStage
  @spec handle_info(:poll | :rows_pending | {:acknowledged, [pos_integer()]}, state()) ::
          result()
  def handle_info(:poll, state), do: emit(%{state | timer: nil})

  def handle_info(:rows_pending, state), do: emit(state)

  def handle_info({:acknowledged, ids}, state),
    do: emit(update_in(state.in_flight, &MapSet.difference(&1, MapSet.new(ids))))

  @impl Broadway.Producer
  @spec prepare_for_draining(state()) :: result()
  def prepare_for_draining(state), do: {:noreply, [], %{state | draining?: true}}

  # A row applied or not leaves the pipeline: if its outcome was not stored,
  # it is still pending, and is read again.
  @impl Broadway.Acknowledger
  @spec ack(pid(), [Message.t()], [Message.t()]) :: :ok
  def ack(producer, successful, failed) do
    ids = for %Message{acknowledger: {_module, _ref, id}} <- successful ++ failed, do: id
    send(producer, {:acknowledged, ids})
    :ok
  end

  defp emit(%{draining?: true} = state), do: {:noreply, [], state}
  defp emit(%{demand: 0} = state), do: {:noreply, [], state}

  defp emit(state) do
    rows = pending_rows(state)

    state = %{
      state
      | demand: state.demand - length(rows),
        in_flight: Enum.reduce(rows, state.in_flight, &MapSet.put(&2, &1.id))
    }

    {:noreply, Enum.map(rows, &message/1), poll_later(state)}
  end

  defp pending_rows(state) do
    case row_queue().list_pending(state.demand, MapSet.to_list(state.in_flight)) do
      {:ok, rows} -> rows
      {:error, :unavailable} -> []
    end
  end

  defp poll_later(%{demand: demand, timer: nil} = state) when demand > 0,
    do: %{state | timer: Process.send_after(self(), :poll, state.poll_interval)}

  defp poll_later(state), do: state

  defp message(row), do: %Message{data: row, acknowledger: {__MODULE__, self(), row.id}}

  @spec row_queue() :: RowQueue.t()
  defp row_queue, do: Config.fetch!(LoyaltyEngine.Imports, :row_queue)
end
