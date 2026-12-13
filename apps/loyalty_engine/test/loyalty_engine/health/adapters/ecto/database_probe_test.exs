defmodule LoyaltyEngine.Health.Adapters.Ecto.DatabaseProbeTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Health.Adapters.Ecto.DatabaseProbe

  test "[BE_3_1] reports a reachable PostgreSQL database within the time limit" do
    assert DatabaseProbe.check(2_000) == :ok
  end

  test "[BE_4_1] reports an unavailable database when it cannot get a connection" do
    # A process without access to the test's sandbox connection, as when the
    # pool has no connection to give.
    parent = self()
    spawn(fn -> send(parent, {:checked, DatabaseProbe.check(2_000)}) end)

    assert_receive {:checked, {:error, :unavailable}}, 2_000
  end

  test "[BE_4_1] reports an unavailable database when it does not answer within the time limit" do
    # A transaction holds the test's only connection, so the check waits for it.
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          send(parent, :connection_held)
          receive do: (:release -> :ok)
        end)
      end)

    # Generous wait: the first transaction can be slow right after compiling.
    assert_receive :connection_held, 2_000

    assert DatabaseProbe.check(100) == {:error, :unavailable}

    send(holder.pid, :release)
    Task.await(holder)
  end
end
