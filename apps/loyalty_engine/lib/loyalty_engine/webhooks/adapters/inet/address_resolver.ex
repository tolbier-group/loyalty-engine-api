defmodule LoyaltyEngine.Webhooks.Adapters.Inet.AddressResolver do
  @moduledoc """
  Adapter of the `AddressResolver` port (D62) through the system's resolver,
  as Erlang's `:inet` uses it, for both IPv4 and IPv6.
  """

  @behaviour LoyaltyEngine.Webhooks.Ports.AddressResolver

  @impl true
  @spec resolve(String.t()) :: {:ok, [:inet.ip_address(), ...]} | {:error, :unresolved}
  def resolve(host) do
    name = String.to_charlist(host)

    case Enum.flat_map([:inet, :inet6], &addresses(name, &1)) do
      [] -> {:error, :unresolved}
      addresses -> {:ok, addresses}
    end
  end

  defp addresses(name, family) do
    case :inet.getaddrs(name, family) do
      {:ok, addresses} -> addresses
      {:error, _reason} -> []
    end
  end
end
