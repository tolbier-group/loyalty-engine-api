defmodule LoyaltyEngine.Webhooks.PublicAddress do
  @moduledoc """
  Whether a delivery may connect to an IP address (D62): only to a public one,
  so a partner cannot reach, or probe through its deliveries' errors, the
  platform's own network or any other private one.

  An IPv4 address is public unless it is in a range that IANA reserves, such
  as private, loopback, link-local, shared, documentation, benchmarking,
  multicast, or future use. An IPv6 address is public only in the global
  unicast range, `2000::/3`, outside its reserved blocks; an IPv4 address
  written as IPv6, mapped or through NAT64, is judged as IPv4.
  """

  import Bitwise

  # {first address as an integer, prefix length} of each reserved IPv4 block.
  @reserved_v4 [
    {"0.0.0.0", 8},
    {"10.0.0.0", 8},
    {"100.64.0.0", 10},
    {"127.0.0.0", 8},
    {"169.254.0.0", 16},
    {"172.16.0.0", 12},
    {"192.0.0.0", 24},
    {"192.0.2.0", 24},
    {"192.88.99.0", 24},
    {"192.168.0.0", 16},
    {"198.18.0.0", 15},
    {"198.51.100.0", 24},
    {"203.0.113.0", 24},
    {"224.0.0.0", 4},
    {"240.0.0.0", 4}
  ]

  # The reserved blocks inside 2000::/3: IETF protocols, such as Teredo,
  # documentation, and 6to4, which leads to an IPv4 address unchecked.
  @reserved_global_v6 [
    {"2001::", 23},
    {"2001:db8::", 32},
    {"2002::", 16},
    {"3fff::", 20}
  ]

  @doc "Whether a delivery may connect to the address."
  @spec public?(:inet.ip_address()) :: boolean()
  def public?({_, _, _, _} = address), do: not in_any?(v4(address), 32, ranges(@reserved_v4))

  def public?({0, 0, 0, 0, 0, 0xFFFF, high, low}), do: public?(embedded_v4(high, low))
  def public?({0x64, 0xFF9B, 0, 0, 0, 0, high, low}), do: public?(embedded_v4(high, low))

  def public?({_, _, _, _, _, _, _, _} = address) do
    value = v6(address)

    in_range?(value, 128, {v6("2000::"), 3}) and
      not in_any?(value, 128, ranges(@reserved_global_v6))
  end

  defp embedded_v4(high, low), do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}

  defp in_any?(value, bits, ranges), do: Enum.any?(ranges, &in_range?(value, bits, &1))

  defp in_range?(value, bits, {first, prefix}),
    do: value >>> (bits - prefix) == first >>> (bits - prefix)

  defp ranges(blocks), do: for({first, prefix} <- blocks, do: {parse(first), prefix})

  defp parse(text) do
    {:ok, address} = :inet.parse_address(String.to_charlist(text))
    if tuple_size(address) == 4, do: v4(address), else: v6(address)
  end

  defp v4({a, b, c, d}), do: a <<< 24 ||| b <<< 16 ||| c <<< 8 ||| d

  defp v6(text) when is_binary(text), do: parse(text)
  defp v6(address), do: address |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< 16 ||| &1))
end
