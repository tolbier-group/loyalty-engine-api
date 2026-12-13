defmodule LoyaltyEngine.Imports.Adapters.Postgres.RowArrivals do
  @moduledoc """
  PostgreSQL adapter of the `RowArrivals` port (D68): it listens on the
  channel that `ImportStore` notifies in the transaction that stores an
  import's rows, so a notification arrives only once they are committed, and
  sends `:rows_pending` to the producers of the pipeline.

  `LISTEN` needs a session of its own, so it opens a connection outside the
  pool, which reconnects by itself. The notifications sent while it is
  disconnected are lost, and the producers' poll reads those rows.
  """

  use GenServer

  @behaviour LoyaltyEngine.Imports.Ports.RowArrivals

  alias LoyaltyEngine.Infrastructure.Repo

  @channel "import_rows_pending"

  @doc "The channel notified when an import's rows are stored."
  @spec channel() :: String.t()
  def channel, do: @channel

  @doc "Starts listening for the producers of a pipeline."
  @spec start_link(Broadway.name()) :: GenServer.on_start()
  def start_link(pipeline), do: GenServer.start_link(__MODULE__, pipeline)

  @impl GenServer
  @spec init(Broadway.name()) :: {:ok, Broadway.name()}
  def init(pipeline) do
    {:ok, notifications} = Postgrex.Notifications.start_link(connection())
    Postgrex.Notifications.listen(notifications, @channel)
    {:ok, pipeline}
  end

  @impl GenServer
  @spec handle_info({:notification, pid(), reference(), String.t(), String.t()}, Broadway.name()) ::
          {:noreply, Broadway.name()}
  def handle_info({:notification, _connection, _reference, @channel, _payload}, pipeline) do
    for name <- Broadway.producer_names(pipeline),
        pid = Process.whereis(name),
        do: send(pid, :rows_pending)

    {:noreply, pipeline}
  end

  # The Repo's connection, without its pool, and connected again when it is
  # lost.
  defp connection, do: Keyword.merge(Repo.config(), auto_reconnect: true, sync_connect: false)
end
