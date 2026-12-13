defmodule LoyaltyEngineApi.Sessions.ThrottleTest do
  # Changes the application environment, so it does not run async.
  use ExUnit.Case, async: false

  @moduletag :unit

  alias LoyaltyEngineApi.Sessions.Throttle

  setup do
    Application.put_env(:loyalty_engine_api, :client_ip_header, "fly-client-ip")
    on_exit(fn -> Application.delete_env(:loyalty_engine_api, :client_ip_header) end)
  end

  test "[BE_7_5] counts the address of the proxy's header, not the proxy's own" do
    client = "203.0.113.#{:rand.uniform(254)}-#{System.unique_integer([:positive])}"

    conn = fn peer ->
      %{Plug.Test.conn(:post, "/") | remote_ip: peer}
      |> Plug.Conn.put_req_header("fly-client-ip", client)
    end

    for n <- 1..20, do: assert(Throttle.check(conn.({10, 0, 0, n}), nil) == :ok)

    assert {:error, {:too_many_requests, seconds}} = Throttle.check(conn.({10, 0, 1, 1}), nil)
    assert seconds in 1..3600
  end

  test "[BE_11_9] applies the configured limits and window" do
    previous = Application.fetch_env!(:loyalty_engine_api, Throttle)

    Application.put_env(:loyalty_engine_api, Throttle,
      window_ms: 2_000,
      per_address: 2,
      per_email: 1
    )

    on_exit(fn -> Application.put_env(:loyalty_engine_api, Throttle, previous) end)

    unique = System.unique_integer([:positive])
    email = "configured-#{unique}@example.com"
    conn = fn n -> %{Plug.Test.conn(:post, "/") | remote_ip: {10, 9, rem(unique, 250), n}} end

    by_address =
      Plug.Conn.put_req_header(
        conn.(1),
        "fly-client-ip",
        "198.51.100.#{rem(unique, 250)}-#{unique}"
      )

    assert Throttle.check(conn.(2), email) == :ok
    assert {:error, {:too_many_requests, seconds}} = Throttle.check(conn.(3), email)
    assert seconds in 1..2

    assert Throttle.check(by_address, nil) == :ok
    assert Throttle.check(by_address, nil) == :ok
    assert {:error, {:too_many_requests, _seconds}} = Throttle.check(by_address, nil)
  end
end
