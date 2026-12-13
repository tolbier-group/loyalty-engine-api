defmodule LoyaltyEngine.Webhooks.Ports.AddressResolver do
  @moduledoc """
  Outbound port of `ManageEndpoint` and `DeliverEvent` (D62): the addresses
  that a host name resolves to, which they check with `PublicAddress`.
  """

  @typedoc "A module that implements this port."
  @type t :: module()

  @doc """
  Every IPv4 and IPv6 address of a host name, or `{:error, :unresolved}`
  when it has none.
  """
  @callback resolve(host :: String.t()) ::
              {:ok, [:inet.ip_address(), ...]} | {:error, :unresolved}
end
