defmodule LoyaltyEngine.Infrastructure.OutageTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  import ExUnit.CaptureLog

  alias LoyaltyEngine.Infrastructure.Outage

  defp postgres_error(code) do
    %Postgrex.Error{
      postgres: %{code: code, pg_code: "00000", severity: "FATAL", message: "#{code}"}
    }
  end

  # Raises the error the first time it is called, and returns `:done` after.
  defp failing_once(error) do
    test = self()

    fn ->
      send(test, :called)
      if Process.put(:failed?, true), do: :done, else: raise(error)
    end
  end

  test "[BE_10_9] returns the result of a function that does not fail" do
    assert Outage.wait_out(fn -> :done end) == :done
  end

  test "[BE_10_9] calls again a function that fails while the database is unavailable" do
    for error <- [
          %DBConnection.ConnectionError{message: "connection refused"},
          postgres_error(:admin_shutdown),
          postgres_error(:crash_shutdown)
        ] do
      Process.delete(:failed?)

      log =
        capture_log(fn -> assert Outage.wait_out(failing_once(error)) == :done end)

      assert log =~ "the database is unavailable"
    end
  end

  test "[BE_10_9] raises any other error, without calling again" do
    for error <- [
          %RuntimeError{message: "boom"},
          postgres_error(:unique_violation),
          %Postgrex.Error{message: "invalid argument"}
        ] do
      Process.delete(:failed?)
      assert_raise error.__struct__, fn -> Outage.wait_out(failing_once(error)) end
      assert_received :called
      refute_received :called
    end
  end
end
