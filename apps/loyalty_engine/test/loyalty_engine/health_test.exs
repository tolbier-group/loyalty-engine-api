defmodule LoyaltyEngine.HealthTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  import Mox

  alias LoyaltyEngine.Health
  alias LoyaltyEngine.Health.DatabaseCheckerMock
  alias LoyaltyEngine.Infrastructure.Config

  setup :verify_on_exit!

  test "[BE_3_1] is ready when the configured adapter reaches the database" do
    expect(DatabaseCheckerMock, :check, fn _time_limit_ms -> :ok end)

    assert Health.check_readiness() == :ok
  end

  test "[BE_3_1] is unavailable when the configured adapter cannot reach the database" do
    expect(DatabaseCheckerMock, :check, fn _time_limit_ms -> {:error, :unavailable} end)

    assert Health.check_readiness() == {:error, :unavailable}
  end

  test "[BE_3_2] passes the configured readiness time limit to the adapter" do
    time_limit_ms = Config.fetch!(Health, :readiness_time_limit_ms)
    expect(DatabaseCheckerMock, :check, fn ^time_limit_ms -> :ok end)

    assert Health.check_readiness() == :ok
  end
end
