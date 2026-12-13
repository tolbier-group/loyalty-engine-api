defmodule LoyaltyEngine.Webhooks.Destination do
  @moduledoc """
  Where a delivery to an endpoint's URL connects (D62): the address that its
  host resolves to, only when every address of the host is public, so a
  partner can neither reach nor probe a private network through its
  deliveries. The delivery connects to that address itself, not to the name
  again, so a name that resolves elsewhere a moment later, as in DNS
  rebinding, changes nothing.

  Plain `http` to the local server, which development and tests allow for the
  demo receiver, connects as usual.
  """

  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Webhooks.Ports.AddressResolver
  alias LoyaltyEngine.Webhooks.PublicAddress

  @typedoc "The address to connect to, or `:local` for the local server."
  @type t :: :inet.ip_address() | :local

  @typedoc "Why a URL has no destination."
  @type error :: :not_public | :unresolved

  @doc "Where a delivery to the URL connects."
  @spec resolve(String.t()) :: {:ok, t()} | {:error, error()}
  def resolve(url) do
    case URI.parse(url) do
      %URI{scheme: "http"} -> local()
      %URI{scheme: "https", host: host} when is_binary(host) and host != "" -> public(host)
      _other -> {:error, :unresolved}
    end
  end

  # The changeset stores plain http only to the local server, where allowed.
  defp local do
    if Config.fetch!(LoyaltyEngine.Webhooks, :allow_local_http),
      do: {:ok, :local},
      else: {:error, :not_public}
  end

  defp public(host) do
    with {:ok, [address | _rest] = addresses} <- addresses(host) do
      if Enum.all?(addresses, &PublicAddress.public?/1),
        do: {:ok, address},
        else: {:error, :not_public}
    end
  end

  defp addresses(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, address} -> {:ok, [address]}
      {:error, :einval} -> address_resolver().resolve(host)
    end
  end

  @spec address_resolver() :: AddressResolver.t()
  defp address_resolver, do: Config.fetch!(LoyaltyEngine.Webhooks, :address_resolver)
end
