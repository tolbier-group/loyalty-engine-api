defmodule LoyaltyEngine.Infrastructure.ConfigTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Infrastructure.Config

  test "[BE_3_1] returns the adapter configured for a capability port" do
    assert Config.fetch!(LoyaltyEngine.Health, :database_checker) ==
             LoyaltyEngine.Health.DatabaseCheckerMock
  end

  test "[BE_3_1] returns a setting configured for a capability" do
    assert Config.fetch!(LoyaltyEngine.Health, :readiness_time_limit_ms) == 2_000
  end

  test "[BE_3_1] raises when the capability has no configuration" do
    assert_raise ArgumentError, fn ->
      Config.fetch!(LoyaltyEngine.Unconfigured, :key)
    end
  end

  test "[BE_3_1] raises when the key is not configured for the capability" do
    assert_raise KeyError, fn -> Config.fetch!(LoyaltyEngine.Health, :unknown_key) end
  end
end
