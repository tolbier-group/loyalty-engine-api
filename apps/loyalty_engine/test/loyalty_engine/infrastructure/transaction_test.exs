defmodule LoyaltyEngine.Infrastructure.TransactionTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Infrastructure.Transaction

  defp job(name), do: fn -> send(self(), {:ran, name}) end

  test "[BE_7_21] runs a deferred job only after the outermost transaction commits" do
    result =
      Transaction.run(fn ->
        {:ok, :inner} =
          Transaction.run(fn ->
            Transaction.after_commit(job(:inner))
            {:ok, :inner}
          end)

        Transaction.after_commit(job(:outer))
        refute_received {:ran, _name}
        {:ok, :outer}
      end)

    assert result == {:ok, :outer}
    assert_received {:ran, :inner}
    assert_received {:ran, :outer}
  end

  test "[BE_7_21] discards the deferred jobs when the transaction rolls back" do
    assert Transaction.run(fn ->
             Transaction.after_commit(job(:discarded))
             {:error, :rejected}
           end) == {:error, :rejected}

    refute_received {:ran, :discarded}

    assert {:ok, :later} =
             Transaction.run(fn ->
               Transaction.after_commit(job(:later))
               {:ok, :later}
             end)

    assert_received {:ran, :later}
    refute_received {:ran, :discarded}
  end

  test "[BE_7_21] runs a job at once outside a transaction" do
    Transaction.after_commit(job(:now))
    assert_received {:ran, :now}
  end
end
