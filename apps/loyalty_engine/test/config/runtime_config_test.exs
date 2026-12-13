defmodule LoyaltyEngine.RuntimeConfigTest do
  # Not async: the tests change environment variables, which are shared by the
  # whole VM.
  use ExUnit.Case, async: false

  @moduletag :unit

  @runtime_config Path.expand("../../../../config/runtime.exs", __DIR__)
  # The settings that only tune behavior (step 11.9): each variable, its
  # default, where the configuration keeps it, and the value it gets, in the
  # unit the code uses, from the default and from 3.
  @tuning [
    {"SIGN_IN_LINK_VALIDITY_MINUTES", "15",
     [:loyalty_engine, LoyaltyEngine.Identity, :sign_in_link_validity_s], 900, 180},
    {"INVITATION_VALIDITY_DAYS", "7",
     [:loyalty_engine, LoyaltyEngine.Identity, :invitation_validity_s], 604_800, 259_200},
    {"SESSION_VALIDITY_DAYS", "60",
     [:loyalty_engine, LoyaltyEngine.Identity, :session_validity_s], 5_184_000, 259_200},
    {"PERSONAL_TOKEN_VALIDITY_HOURS", "24",
     [:loyalty_engine, LoyaltyEngine.Identity, :personal_token_validity_s], 86_400, 10_800},
    {"PERSONAL_TOKEN_MAX_VALIDITY_DAYS", "30",
     [:loyalty_engine, LoyaltyEngine.Identity, :personal_token_max_validity_days], 30, 3},
    {"EMAIL_VERIFICATION_VALIDITY_MINUTES", "15",
     [:loyalty_engine, LoyaltyEngine.Identity, :email_verification_validity_s], 900, 180},
    {"SIGN_IN_RATE_WINDOW_MINUTES", "60",
     [:loyalty_engine_api, LoyaltyEngineApi.Sessions.Throttle, :window_ms], 3_600_000, 180_000},
    {"SIGN_IN_RATE_PER_ADDRESS", "20",
     [:loyalty_engine_api, LoyaltyEngineApi.Sessions.Throttle, :per_address], 20, 3},
    {"SIGN_IN_RATE_PER_EMAIL", "5",
     [:loyalty_engine_api, LoyaltyEngineApi.Sessions.Throttle, :per_email], 5, 3},
    {"IMPORT_MAX_BYTES", "10000000", [:loyalty_engine, LoyaltyEngine.Imports, :max_bytes],
     10_000_000, 3},
    {"IMPORT_MAX_LINES", "50000", [:loyalty_engine, LoyaltyEngine.Imports, :max_lines], 50_000,
     3},
    {"IMPORT_PROCESSORS", "4", [:loyalty_engine, LoyaltyEngine.Imports, :processors], 4, 3},
    {"IMPORT_BATCH_SIZE", "100", [:loyalty_engine, LoyaltyEngine.Imports, :batch_size], 100, 3},
    {"WEBHOOK_CONCURRENCY", "10", [:loyalty_engine, Oban, :queues], [webhooks: 10],
     [webhooks: 3]},
    {"WEBHOOK_JOB_RETENTION_DAYS", "7", [:loyalty_engine, Oban, :plugins],
     [{Oban.Plugins.Pruner, max_age: 604_800}], [{Oban.Plugins.Pruner, max_age: 259_200}]}
  ]

  @variables ~w(PGHOST PGPORT PGUSER PGPASSWORD PORT DATABASE_URL SECRET_KEY_BASE POOL_SIZE HEALTH_CHECK_TIMEOUT_MS PAGE_DEFAULT_SIZE PAGE_MAX_SIZE DEV_DATABASE SIGN_IN_URL MAIL_FROM RESEND_API_KEY WEBHOOK_ENCRYPTION_KEY DEMO_LINKS_ENABLED CLIENT_IP_HEADER) ++
               Enum.map(@tuning, &elem(&1, 0))

  setup do
    previous = Map.new(@variables, &{&1, System.get_env(&1)})
    on_exit(fn -> Enum.each(previous, &restore_env/1) end)
    Enum.each(@variables, &System.delete_env/1)
  end

  test "[BE_2_2] reads the database port from PGPORT" do
    System.put_env("PGPORT", "6543")

    assert repo_config(:test)[:port] == 6543
  end

  for env <- [:dev, :test] do
    test "[BE_2_2] uses the local database defaults in #{env} when variables are unset" do
      config = repo_config(unquote(env))

      assert config[:hostname] == "localhost"
      assert config[:port] == 5432
      assert config[:username] == "postgres"
      assert config[:password] == "postgres"
    end

    test "[BE_2_2] reads the database connection from the PG variables in #{env}" do
      System.put_env(%{
        "PGHOST" => "db.test",
        "PGPORT" => "6543",
        "PGUSER" => "someone",
        "PGPASSWORD" => "a-password"
      })

      config = repo_config(unquote(env))

      assert config[:hostname] == "db.test"
      assert config[:port] == 6543
      assert config[:username] == "someone"
      assert config[:password] == "a-password"
    end
  end

  test "[BE_2_2] keeps variables that are set but empty" do
    System.put_env(%{"PGHOST" => "", "PGUSER" => "", "PGPASSWORD" => ""})

    config = repo_config(:test)

    assert config[:hostname] == ""
    assert config[:username] == ""
    assert config[:password] == ""
  end

  for port <- [1, 65_535] do
    test "[BE_2_2] accepts #{port} as PGPORT" do
      System.put_env("PGPORT", "#{unquote(port)}")

      assert repo_config(:test)[:port] == unquote(port)
    end
  end

  for value <- ["", "0", "65536", "-1", "abc", "5432abc", " 5432"] do
    test "[BE_2_2] rejects #{inspect(value)} as PGPORT without showing secrets" do
      System.put_env(%{"PGPORT" => unquote(value), "PGPASSWORD" => "a-password"})

      error = assert_raise RuntimeError, fn -> repo_config(:test) end

      assert error.message ==
               "environment variable PGPORT must be an integer between 1 and 65535"
    end
  end

  test "[BE_2_6] does not read PGPORT in production, whatever POOL_SIZE the shell has" do
    put_production_env()
    System.put_env("PGPORT", "abc")

    refute Keyword.has_key?(repo_config(:prod), :port)
  end

  test "[BE_2_6] uses a pool size of 10 in production when POOL_SIZE is unset" do
    put_production_env()

    assert repo_config(:prod)[:pool_size] == 10
  end

  test "[BE_2_6] reads the production pool size from POOL_SIZE" do
    put_production_env()
    System.put_env("POOL_SIZE", "5")

    assert repo_config(:prod)[:pool_size] == 5
  end

  for value <- ["", "0", "-1", "abc", "10abc"] do
    test "[BE_2_6] rejects #{inspect(value)} as POOL_SIZE naming the variable" do
      put_production_env()
      System.put_env("POOL_SIZE", unquote(value))

      assert_raise RuntimeError,
                   "environment variable POOL_SIZE must be a positive integer",
                   fn -> repo_config(:prod) end
    end
  end

  test "[BE_3_1] reads HEALTH_CHECK_TIMEOUT_MS in production" do
    put_production_env()
    System.put_env("HEALTH_CHECK_TIMEOUT_MS", "1500")

    assert health_config(:prod)[:readiness_time_limit_ms] == 1_500
  end

  test "[BE_3_2] uses a readiness time limit of 2000 ms in development when HEALTH_CHECK_TIMEOUT_MS is unset" do
    assert health_config(:dev)[:readiness_time_limit_ms] == 2_000
  end

  test "[BE_3_2] reads the development readiness time limit from HEALTH_CHECK_TIMEOUT_MS" do
    System.put_env("HEALTH_CHECK_TIMEOUT_MS", "500")

    assert health_config(:dev)[:readiness_time_limit_ms] == 500
  end

  test "[BE_3_2] uses a fixed readiness time limit of 2000 ms in test, whatever HEALTH_CHECK_TIMEOUT_MS holds" do
    System.put_env("HEALTH_CHECK_TIMEOUT_MS", "500")

    assert health_config(:test)[:readiness_time_limit_ms] == 2_000
  end

  for value <- ["", "0", "-1", "abc", "2000ms"] do
    test "[BE_3_2] rejects #{inspect(value)} as HEALTH_CHECK_TIMEOUT_MS naming the variable" do
      System.put_env("HEALTH_CHECK_TIMEOUT_MS", unquote(value))

      assert_raise RuntimeError,
                   "environment variable HEALTH_CHECK_TIMEOUT_MS must be a positive integer",
                   fn -> health_config(:dev) end
    end
  end

  test "[BE_5_3] uses pages of 20 members and at most 100 when the page variables are unset" do
    assert page_config(:dev) == [default_size: 20, max_size: 100]
  end

  test "[BE_5_3] reads the page sizes from PAGE_DEFAULT_SIZE and PAGE_MAX_SIZE" do
    put_production_env()
    System.put_env(%{"PAGE_DEFAULT_SIZE" => "10", "PAGE_MAX_SIZE" => "50"})

    assert page_config(:prod) == [default_size: 10, max_size: 50]
  end

  test "[BE_5_3] uses fixed page sizes in test, whatever the page variables hold" do
    System.put_env(%{"PAGE_DEFAULT_SIZE" => "10", "PAGE_MAX_SIZE" => "50"})

    assert page_config(:test) == [default_size: 20, max_size: 100]
  end

  for value <- ["", "0", "-1", "abc"] do
    test "[BE_5_3] rejects #{inspect(value)} as PAGE_MAX_SIZE naming the variable" do
      System.put_env("PAGE_MAX_SIZE", unquote(value))

      assert_raise RuntimeError,
                   "environment variable PAGE_MAX_SIZE must be a positive integer",
                   fn -> page_config(:dev) end
    end
  end

  for value <- ["0", "51", "abc"] do
    test "[BE_5_3] rejects #{inspect(value)} as PAGE_DEFAULT_SIZE above PAGE_MAX_SIZE or invalid" do
      System.put_env(%{"PAGE_DEFAULT_SIZE" => unquote(value), "PAGE_MAX_SIZE" => "50"})

      assert_raise RuntimeError,
                   "environment variable PAGE_DEFAULT_SIZE must be an integer between 1 and PAGE_MAX_SIZE",
                   fn -> page_config(:dev) end
    end
  end

  test "[BE_6_26] uses the development database when DEV_DATABASE is unset" do
    assert repo_config(:dev)[:database] == "loyalty_engine_dev"
  end

  test "[BE_6_26] reads the development database name from DEV_DATABASE" do
    System.put_env("DEV_DATABASE", "loyalty_engine_requests")

    assert repo_config(:dev)[:database] == "loyalty_engine_requests"
  end

  test "[BE_6_26] ignores DEV_DATABASE in test" do
    System.put_env("DEV_DATABASE", "loyalty_engine_requests")

    refute Keyword.has_key?(repo_config(:test), :database)
  end

  test "[BE_7_5] signs in at the local web client and sends to the local mailbox in dev" do
    config = Config.Reader.read!(@runtime_config, env: :dev)

    assert config[:loyalty_engine][LoyaltyEngine.Identity][:sign_in_url] ==
             "http://localhost:5173/sign-in"

    refute config[:loyalty_engine][LoyaltyEngine.Infrastructure.Mailer]
  end

  for variable <- ~w(SIGN_IN_URL RESEND_API_KEY) do
    test "[BE_7_5] requires #{variable} in production" do
      put_production_env()
      System.delete_env(unquote(variable))

      assert_raise RuntimeError, ~r/#{unquote(variable)} is missing/, fn ->
        Config.Reader.read!(@runtime_config, env: :prod)
      end
    end
  end

  test "[BE_8_2] encrypts the webhook secrets with WEBHOOK_ENCRYPTION_KEY in production" do
    put_production_env()

    config = Config.Reader.read!(@runtime_config, env: :prod)

    assert config[:loyalty_engine][LoyaltyEngine.Infrastructure.EncryptedBinary][:key] ==
             String.duplicate("k", 32)
  end

  for value <- [nil, "not base64!", Base.encode64("too short")] do
    test "[BE_8_2] requires 32 bytes in Base64 in WEBHOOK_ENCRYPTION_KEY, not #{inspect(value)}" do
      put_production_env()

      case unquote(value) do
        nil -> System.delete_env("WEBHOOK_ENCRYPTION_KEY")
        value -> System.put_env("WEBHOOK_ENCRYPTION_KEY", value)
      end

      assert_raise RuntimeError, ~r/WEBHOOK_ENCRYPTION_KEY must hold 32 bytes/, fn ->
        Config.Reader.read!(@runtime_config, env: :prod)
      end
    end
  end

  test "[BE_8_21] sends the sign-in emails with Resend in production, with the demo links off" do
    put_production_env()
    System.put_env("MAIL_FROM", "sign-in@mail.example.com")
    config = Config.Reader.read!(@runtime_config, env: :prod)

    assert Keyword.take(config[:loyalty_engine][LoyaltyEngine.Identity], [
             :sign_in_url,
             :email_verification_url,
             :demo_links_enabled
           ]) == [
             sign_in_url: "https://app.example.com/sign-in",
             email_verification_url: "https://app.example.com/verify-email",
             demo_links_enabled: false
           ]

    assert config[:loyalty_engine][LoyaltyEngine.Infrastructure] == [
             mail_from: "sign-in@mail.example.com"
           ]

    assert config[:loyalty_engine][LoyaltyEngine.Infrastructure.Mailer] == [
             adapter: Swoosh.Adapters.Resend,
             api_key: "re_test"
           ]

    assert config[:swoosh][:local] == false
  end

  test "[BE_8_21] turns the demo links on with DEMO_LINKS_ENABLED, and on in tests" do
    put_production_env()
    System.put_env("DEMO_LINKS_ENABLED", "true")
    prod_config = Config.Reader.read!(@runtime_config, env: :prod)
    test_config = Config.Reader.read!(@runtime_config, env: :test)

    assert prod_config[:loyalty_engine][LoyaltyEngine.Identity][:demo_links_enabled]
    assert test_config[:loyalty_engine][LoyaltyEngine.Identity][:demo_links_enabled]
  end

  for {variable, default, path, from_default, from_three} <- @tuning do
    @tag variable: variable, path: path
    test "[BE_11_9] uses #{default} when #{variable} is unset", %{path: path} do
      assert get_in(Config.Reader.read!(@runtime_config, env: :dev), path) ==
               unquote(Macro.escape(from_default))
    end

    @tag variable: variable, path: path
    test "[BE_11_9] reads #{variable}, in production too", %{variable: variable, path: path} do
      put_production_env()
      System.put_env(variable, "3")

      for env <- [:dev, :prod] do
        assert get_in(Config.Reader.read!(@runtime_config, env: env), path) ==
                 unquote(Macro.escape(from_three))
      end
    end

    @tag variable: variable, path: path
    test "[BE_11_9] uses #{default} in test, whatever #{variable} holds",
         %{variable: variable, path: path} do
      System.put_env(variable, "3")

      assert get_in(Config.Reader.read!(@runtime_config, env: :test), path) ==
               unquote(Macro.escape(from_default))
    end

    for value <- ["", "0", "-1", "abc", "5 "] do
      @tag variable: variable
      test "[BE_11_9] rejects #{inspect(value)} as #{variable} naming the variable",
           %{variable: variable} do
        System.put_env(variable, unquote(value))

        assert_raise RuntimeError,
                     "environment variable #{variable} must be a positive integer",
                     fn -> Config.Reader.read!(@runtime_config, env: :dev) end
      end
    end
  end

  test "[BE_11_9] reads the client address from fly-client-ip in production only, by default" do
    put_production_env()

    assert client_ip_header(:prod) == "fly-client-ip"
    assert client_ip_header(:dev) == nil
    assert client_ip_header(:test) == nil
  end

  test "[BE_11_9] reads the client address header from CLIENT_IP_HEADER, in lowercase" do
    put_production_env()
    System.put_env("CLIENT_IP_HEADER", "X-Forwarded-For")

    assert client_ip_header(:prod) == "x-forwarded-for"
    assert client_ip_header(:dev) == "x-forwarded-for"
    assert client_ip_header(:test) == nil
  end

  test "[BE_11_9] uses the peer's address when CLIENT_IP_HEADER is empty" do
    put_production_env()
    System.put_env("CLIENT_IP_HEADER", "")

    assert client_ip_header(:prod) == nil
  end

  for value <- ["x forwarded", "x-ip:", "ñ"] do
    test "[BE_11_9] rejects #{inspect(value)} as CLIENT_IP_HEADER naming the variable" do
      System.put_env("CLIENT_IP_HEADER", unquote(value))

      assert_raise RuntimeError,
                   "environment variable CLIENT_IP_HEADER must be a header name or empty",
                   fn -> client_ip_header(:dev) end
    end
  end

  for variable <- ~w(DATABASE_URL SECRET_KEY_BASE SIGN_IN_URL RESEND_API_KEY),
      value <- [nil, ""] do
    test "[BE_11_13] requires #{variable} in production, rejecting #{inspect(value)}" do
      put_production_env()

      case unquote(value) do
        nil -> System.delete_env(unquote(variable))
        value -> System.put_env(unquote(variable), value)
      end

      assert_raise RuntimeError, ~r/environment variable #{unquote(variable)} is missing/, fn ->
        Config.Reader.read!(@runtime_config, env: :prod)
      end
    end
  end

  defp client_ip_header(env) do
    @runtime_config
    |> Config.Reader.read!(env: env)
    |> get_in([:loyalty_engine_api, :client_ip_header])
  end

  defp page_config(env) do
    @runtime_config
    |> Config.Reader.read!(env: env)
    |> get_in([:loyalty_engine, LoyaltyEngine.Infrastructure.Page])
  end

  defp health_config(env) do
    @runtime_config
    |> Config.Reader.read!(env: env)
    |> get_in([:loyalty_engine, LoyaltyEngine.Health])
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

  defp repo_config(env) do
    @runtime_config
    |> Config.Reader.read!(env: env)
    |> get_in([:loyalty_engine, LoyaltyEngine.Infrastructure.Repo])
  end

  defp restore_env({name, nil}), do: System.delete_env(name)
  defp restore_env({name, value}), do: System.put_env(name, value)
end
