defmodule LoyaltyEngineApi.ClientAddressTest do
  # Changes the application environment, so it does not run async.
  use ExUnit.Case, async: false

  @moduletag :unit

  alias LoyaltyEngineApi.ClientAddress

  defp conn(peer, header \\ nil) do
    conn = %{Plug.Test.conn(:get, "/") | remote_ip: peer}
    if header, do: Plug.Conn.put_req_header(conn, "fly-client-ip", header), else: conn
  end

  test "[BE_11_3] without a proxy's header, the client is the request's peer" do
    Application.delete_env(:loyalty_engine_api, :client_ip_header)

    assert ClientAddress.ip(conn({198, 51, 100, 1}, "203.0.113.7")) == {198, 51, 100, 1}
    assert ClientAddress.text(conn({198, 51, 100, 1})) == "198.51.100.1"
  end

  test "[BE_11_3] behind a proxy, the client is the address in its header, if it is one" do
    Application.put_env(:loyalty_engine_api, :client_ip_header, "fly-client-ip")
    on_exit(fn -> Application.delete_env(:loyalty_engine_api, :client_ip_header) end)

    assert ClientAddress.ip(conn({10, 0, 0, 1}, " 203.0.113.7 ")) == {203, 0, 113, 7}

    assert ClientAddress.ip(conn({10, 0, 0, 1}, "2001:db8::1")) ==
             {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}

    assert ClientAddress.ip(conn({10, 0, 0, 1}, "not an address")) == nil
    assert ClientAddress.text(conn({10, 0, 0, 1}, "203.0.113.7")) == "203.0.113.7"
    assert ClientAddress.ip(conn({10, 0, 0, 1})) == {10, 0, 0, 1}
  end
end
