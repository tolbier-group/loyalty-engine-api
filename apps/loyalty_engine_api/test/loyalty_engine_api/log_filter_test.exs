defmodule LoyaltyEngineApi.LogFilterTest do
  # Raises the global log level to debug, where Phoenix logs the parameters.
  use LoyaltyEngineApi.ConnCase, async: false

  @moduletag :http

  import ExUnit.CaptureLog
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore

  setup do
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "[BE_11_21] keeps passwords, tokens, secrets, and keys out of the logged parameters",
       %{conn: conn} do
    secrets = %{
      "token" => "sign-in-token-value",
      "password" => "password-value",
      "webhookSecret" => "webhook-secret-value",
      "apiKey" => "api-key-value",
      "secret_key" => "snake-case-value"
    }

    log =
      capture_log([level: :debug], fn ->
        conn
        |> put_req_header("content-type", "application/vnd.api+json")
        |> post(~p"/api/v1/sessions", %{
          "data" => %{
            "type" => "sessions",
            "attributes" => Map.put(secrets, "email", "ada@example.com")
          }
        })
      end)

    assert log =~ "Parameters:"
    assert log =~ "ada@example.com"

    for {name, value} <- secrets do
      assert log =~ ~s("#{name}" => "[FILTERED]")
      refute log =~ value
    end
  end
end
