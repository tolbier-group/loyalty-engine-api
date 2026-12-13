defmodule LoyaltyEngine.Webhooks.FakeAddressResolver do
  @moduledoc """
  The tests' `AddressResolver`, without the network: a host under
  `.internal`, as on Fly's private network, or `private.example` resolves to
  a private address, one under `mixed.example` to a public and a private one,
  one under `unknown.example` to none, and any other to a public address.
  """

  @behaviour LoyaltyEngine.Webhooks.Ports.AddressResolver

  @public {93, 184, 215, 14}
  @private {10, 0, 0, 7}

  @doc "The public address that every other host resolves to."
  def public_address, do: @public

  @impl true
  def resolve(host) do
    cond do
      String.ends_with?(host, ".internal") -> {:ok, [{0xFDAA, 0, 0, 0, 0, 0, 0, 2}]}
      host == "private.example" -> {:ok, [@private]}
      String.ends_with?(host, "mixed.example") -> {:ok, [@public, @private]}
      String.ends_with?(host, "unknown.example") -> {:error, :unresolved}
      true -> {:ok, [@public]}
    end
  end
end
