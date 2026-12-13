defmodule LoyaltyEngine.Webhooks.PublicAddressTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Webhooks.PublicAddress

  defp public?(text) do
    {:ok, address} = :inet.parse_address(String.to_charlist(text))
    PublicAddress.public?(address)
  end

  for address <- ~w(
        93.184.215.14 8.8.8.8 1.1.1.1 100.63.255.255 100.128.0.0 172.15.255.255
        172.32.0.0 192.167.255.255 223.255.255.255
        2a00:1450:4001::1 2606:4700::1111 2001:200::1
        ::ffff:93.184.215.14 64:ff9b::808:808
      ) do
    test "[RM_11_16] #{address} is public" do
      assert public?(unquote(address))
    end
  end

  for address <- ~w(
        0.0.0.0 10.0.0.1 100.64.0.1 127.0.0.1 169.254.169.254 172.16.0.1
        172.31.255.255 192.0.0.1 192.0.2.1 192.88.99.1 192.168.1.1 198.18.0.1
        198.51.100.1 203.0.113.1 224.0.0.1 239.255.255.255 240.0.0.1
        255.255.255.255
        :: ::1 fc00::1 fdaa::2 fe80::1 fec0::1 ff02::1 100::1 2001::1
        2001:db8::1 2002:a00:1::1 3fff::1
        ::ffff:10.0.0.1 ::ffff:127.0.0.1 64:ff9b::a00:1 ::a00:1
      ) do
    test "[RM_11_16] #{address} is private or reserved" do
      refute public?(unquote(address))
    end
  end
end
