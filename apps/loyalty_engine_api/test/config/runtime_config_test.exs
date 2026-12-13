defmodule LoyaltyEngineApi.RuntimeConfigTest do
  # Not async: the tests change environment variables, which are shared by the
  # whole VM.
  use ExUnit.Case, async: false

  @moduletag :unit

  @runtime_config Path.expand("../../../../config/runtime.exs", __DIR__)

  @variables ~w(PORT CORS_ALLOWED_ORIGINS DATABASE_URL SECRET_KEY_BASE SIGN_IN_URL RESEND_API_KEY WEBHOOK_ENCRYPTION_KEY)

  setup do
    previous = Map.new(@variables, &{&1, System.get_env(&1)})
    on_exit(fn -> Enum.each(previous, &restore_env/1) end)
    Enum.each(@variables, &System.delete_env/1)
  end

  test "[BE_2_2] uses port 4000 when PORT is unset" do
    assert http_port() == 4000
  end

  test "[BE_2_2] reads the HTTP port from PORT" do
    System.put_env("PORT", "4321")

    assert http_port() == 4321
  end

  for value <- ["", "0", "65536", "abc", "4000abc"] do
    test "[BE_2_2] rejects #{inspect(value)} as PORT naming the variable" do
      System.put_env("PORT", unquote(value))

      assert_raise RuntimeError,
                   "environment variable PORT must be an integer between 1 and 65535",
                   &http_port/0
    end
  end

  test "[BE_2_6] leaves the test HTTP port to runtime.exs" do
    endpoint =
      "../../../../config/config.exs"
      |> Path.expand(__DIR__)
      |> Config.Reader.read!(env: :test)
      |> get_in([:loyalty_engine_api, LoyaltyEngineApi.Endpoint])

    refute Keyword.has_key?(endpoint[:http], :port)
  end

  defp http_port do
    @runtime_config
    |> Config.Reader.read!(env: :test)
    |> get_in([:loyalty_engine_api, LoyaltyEngineApi.Endpoint, :http, :port])
  end

  test "[BE_3_2] allows no CORS origin in development and production when CORS_ALLOWED_ORIGINS is unset" do
    put_production_env()

    assert allowed_origins(:dev) == []
    assert allowed_origins(:prod) == []
  end

  test "[BE_3_2] uses the fictitious test origin in test, whatever CORS_ALLOWED_ORIGINS holds" do
    assert allowed_origins(:test) == ["https://client.test"]

    System.put_env("CORS_ALLOWED_ORIGINS", "http://localhost:3000")

    assert allowed_origins(:test) == ["https://client.test"]
  end

  test "[BE_3_2] reads the allowed CORS origins from CORS_ALLOWED_ORIGINS" do
    System.put_env("CORS_ALLOWED_ORIGINS", "https://app.example.com, http://localhost:3000")

    assert allowed_origins(:dev) == ["https://app.example.com", "http://localhost:3000"]
  end

  test "[BE_3_2] allows no CORS origin when CORS_ALLOWED_ORIGINS is set but empty" do
    System.put_env("CORS_ALLOWED_ORIGINS", "")

    assert allowed_origins(:dev) == []
  end

  for value <- [
        "*",
        "https://app.example.com,*",
        "app.example.com",
        "ftp://app.example.com",
        "https://app.example.com/",
        "https://app.example.com/path",
        "https://app.example.com:99999",
        "https://app.example.com,,http://localhost:3000"
      ] do
    test "[BE_3_2] rejects #{inspect(value)} as CORS_ALLOWED_ORIGINS without showing it" do
      System.put_env("CORS_ALLOWED_ORIGINS", unquote(value))

      error = assert_raise RuntimeError, fn -> allowed_origins(:dev) end

      assert error.message ==
               "environment variable CORS_ALLOWED_ORIGINS must be a comma-separated list " <>
                 "of origins such as https://app.example.com, without paths or wildcards"
    end
  end

  defp allowed_origins(env) do
    @runtime_config
    |> Config.Reader.read!(env: env)
    |> get_in([:loyalty_engine_api, LoyaltyEngineApi.Cors, :allowed_origins])
  end

  defp put_production_env do
    System.put_env(%{
      "DATABASE_URL" => "ecto://user:pass@db.test/loyalty_engine",
      "SECRET_KEY_BASE" => String.duplicate("a", 64),
      "SIGN_IN_URL" => "https://app.example.com/sign-in",
      "RESEND_API_KEY" => "re_test",
      "WEBHOOK_ENCRYPTION_KEY" => String.duplicate("k", 32) |> Base.encode64()
    })
  end

  defp restore_env({name, nil}), do: System.delete_env(name)
  defp restore_env({name, value}), do: System.put_env(name, value)
end
