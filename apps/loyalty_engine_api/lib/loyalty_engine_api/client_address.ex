defmodule LoyaltyEngineApi.ClientAddress do
  @moduledoc """
  The address of a request's client: the request's peer, or, behind a proxy,
  the header that the `:client_ip_header` setting names, such as
  `fly-client-ip` on Fly.io, whose proxy sets it, overwriting any value a
  client sends (D47, step 11.18). `Sessions.Throttle` counts requests by it
  (D42), and an API key limited to address ranges is checked against it
  (D47). The header must be one the proxy overwrites, never one it appends
  to, such as `X-Forwarded-For`.
  """

  @doc "The client's address as it was given, to count its requests."
  @spec text(Plug.Conn.t()) :: String.t()
  def text(conn) do
    case header(conn) do
      [address | _rest] -> address
      _none -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  @doc "The client's address, or `nil` when the proxy's header holds none."
  @spec ip(Plug.Conn.t()) :: :inet.ip_address() | nil
  def ip(conn) do
    case header(conn) do
      [address | _rest] -> parse(address)
      _none -> conn.remote_ip
    end
  end

  defp header(conn) do
    header = Application.get_env(:loyalty_engine_api, :client_ip_header)
    header && Plug.Conn.get_req_header(conn, header)
  end

  defp parse(address) do
    case :inet.parse_strict_address(address |> String.trim() |> String.to_charlist()) do
      {:ok, ip} -> ip
      {:error, _reason} -> nil
    end
  end
end
