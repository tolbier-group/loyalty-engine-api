defmodule LoyaltyEngine.Imports.Pipeline.ProducerTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  import Mox

  alias Broadway.Message
  alias LoyaltyEngine.Imports.Pipeline.Producer
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Imports.RowQueueMock

  setup :verify_on_exit!

  setup do
    {:producer, state} = Producer.init(poll_interval: 5)
    %{state: state}
  end

  defp expect_pending(limit, in_flight, result) do
    expect(RowQueueMock, :list_pending, fn ^limit, excluded ->
      assert Enum.sort(excluded) == in_flight
      result
    end)
  end

  defp ids(messages), do: Enum.map(messages, & &1.data.id)

  test "[BE_10_3] emits as many pending rows as demanded", %{state: state} do
    expect_pending(2, [], {:ok, [%Row{id: 1}, %Row{id: 2}]})

    assert {:noreply, messages, _state} = Producer.handle_demand(2, state)
    assert ids(messages) == [1, 2]
    refute_receive :poll, 20
  end

  test "[BE_10_3] looks again later when no rows are left", %{state: state} do
    expect_pending(3, [], {:ok, [%Row{id: 1}]})
    {:noreply, [_message], state} = Producer.handle_demand(3, state)
    assert_receive :poll

    expect_pending(2, [1], {:ok, [%Row{id: 2}, %Row{id: 3}]})
    assert {:noreply, messages, _state} = Producer.handle_info(:poll, state)
    assert ids(messages) == [2, 3]
  end

  test "[BE_10_3] looks again later when the database is unavailable", %{state: state} do
    expect_pending(1, [], {:error, :unavailable})

    assert {:noreply, [], _state} = Producer.handle_demand(1, state)
    assert_receive :poll
  end

  test "[BE_10_3] looks for no more rows while it drains", %{state: state} do
    expect_pending(1, [], {:ok, []})
    {:noreply, [], state} = Producer.handle_demand(1, state)

    {:noreply, [], state} = Producer.prepare_for_draining(state)
    assert {:noreply, [], _state} = Producer.handle_info(:poll, state)
  end

  test "[BE_11_7] emits a row again only once it is acknowledged, and reads at once then",
       %{state: state} do
    expect_pending(1, [], {:ok, [%Row{id: 1}]})
    {:noreply, [message], state} = Producer.handle_demand(1, state)

    expect_pending(1, [1], {:ok, []})
    {:noreply, [], state} = Producer.handle_demand(1, state)

    {module, ref, _data} = message.acknowledger
    :ok = module.ack(ref, [], [message])
    assert_received {:acknowledged, [1]} = acknowledged

    # An acknowledged customer can release the operations that waited for it.
    expect_pending(1, [], {:ok, [%Row{id: 1}]})
    assert {:noreply, [%Message{}], _state} = Producer.handle_info(acknowledged, state)
  end

  test "[BE_11_7] reads at once when an import's rows are stored", %{state: state} do
    expect_pending(2, [], {:ok, []})
    {:noreply, [], state} = Producer.handle_demand(2, state)

    expect_pending(2, [], {:ok, [%Row{id: 1}]})
    assert {:noreply, messages, state} = Producer.handle_info(:rows_pending, state)
    assert ids(messages) == [1]

    # With no demand left, a notification reads nothing.
    expect_pending(1, [1], {:ok, [%Row{id: 2}]})
    {:noreply, [_message], state} = Producer.handle_info(:rows_pending, state)
    assert {:noreply, [], _state} = Producer.handle_info(:rows_pending, state)
  end
end
