defmodule LoyaltyEngine.SettingsTest do
  # Changes the application environment, so it does not run async.
  use ExUnit.Case, async: false

  @moduletag :unit

  alias LoyaltyEngine.Settings
  alias LoyaltyEngine.Webhooks.Adapters.Oban.DeliveryWorker
  alias LoyaltyEngine.Webhooks.DeliveryPolicy

  test "[BE_11_4] gives the limits in force, the personal tokens' included, read from the contexts that apply them" do
    assert Settings.current() == %{
             webhooks: %{
               max_attempts: 8,
               retry_delays_s: [5, 300, 1_800, 7_200, 18_000, 36_000, 36_000],
               response_timeout_s: 10,
               signature_tolerance_s: 300
             },
             imports: %{max_bytes: 10_000_000, max_lines: 50_000, max_line_bytes: 10_000},
             pagination: %{default_size: 20, max_size: 100},
             movements: %{max_amount: 1_000_000_000},
             api_keys: %{max_allowed_ips: 20},
             personal_tokens: %{default_validity_s: 86_400, max_validity_days: 30}
           }
  end

  test "[BE_11_12] gives the configured values, such as the import limits and page sizes" do
    put_setting(LoyaltyEngine.Imports, max_bytes: 2_000, max_lines: 3)
    put_setting(LoyaltyEngine.Infrastructure.Page, default_size: 5, max_size: 10)

    assert %{
             imports: %{max_bytes: 2_000, max_lines: 3},
             pagination: %{default_size: 5, max_size: 10}
           } = Settings.current()
  end

  test "[BE_11_12] the delivery worker applies the policy it publishes" do
    policy = DeliveryPolicy.policy()

    assert DeliveryWorker.new(%{event_id: 1}).changes.max_attempts == policy.max_attempts

    waits = Enum.map(1..policy.max_attempts, &DeliveryWorker.backoff(%Oban.Job{attempt: &1}))
    assert waits == policy.retry_delays_s ++ [List.last(policy.retry_delays_s)]
    assert DeliveryWorker.timeout(%Oban.Job{}) > policy.response_timeout_s * 1_000
  end

  defp put_setting(capability, values) do
    previous = Application.fetch_env!(:loyalty_engine, capability)
    Application.put_env(:loyalty_engine, capability, Keyword.merge(previous, values))
    on_exit(fn -> Application.put_env(:loyalty_engine, capability, previous) end)
  end
end
