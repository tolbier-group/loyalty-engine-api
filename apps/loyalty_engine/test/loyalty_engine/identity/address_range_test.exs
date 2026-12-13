defmodule LoyaltyEngine.Identity.AddressRangeTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Identity.AddressRange

  test "[BE_11_3] reads IPv4 and IPv6 ranges and single addresses in their canonical form" do
    for {text, canonical} <- [
          {"203.0.113.0/24", "203.0.113.0/24"},
          {" 203.0.113.7 ", "203.0.113.7/32"},
          {"0.0.0.0/0", "0.0.0.0/0"},
          {"2001:DB8::/32", "2001:db8::/32"},
          {"2001:db8::1", "2001:db8::1/128"},
          {"::/0", "::/0"}
        ] do
      assert {:ok, range} = AddressRange.parse(text)
      assert AddressRange.to_string(range) == canonical
    end
  end

  test "[BE_11_3] rejects what is not a range, and a range with bits set after its prefix" do
    for invalid <- [
          "",
          "localhost",
          "203.0.113",
          "203.0.113.0/33",
          "2001:db8::/129",
          "203.0.113.0/-1",
          "203.0.113.0/x",
          "203.0.113.0/24/1",
          "203.0.113.7/24",
          "2001:db8::1/32",
          nil,
          42
        ] do
      assert AddressRange.parse(invalid) == :error
    end
  end

  test "[BE_11_3] contains the addresses of its family within its prefix" do
    {:ok, v4} = AddressRange.parse("203.0.113.0/24")
    {:ok, v6} = AddressRange.parse("2001:db8::/32")
    {:ok, any} = AddressRange.parse("0.0.0.0/0")

    assert AddressRange.member?(v4, {203, 0, 113, 255})
    refute AddressRange.member?(v4, {203, 0, 114, 0})
    assert AddressRange.member?(v6, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})
    refute AddressRange.member?(v6, {0x2001, 0xDB9, 0, 0, 0, 0, 0, 1})
    refute AddressRange.member?(v4, {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})
    assert AddressRange.member?(any, {198, 51, 100, 1})
  end

  test "[BE_11_3] an IPv4 range contains its addresses mapped into IPv6" do
    {:ok, v4} = AddressRange.parse("203.0.113.0/24")

    assert AddressRange.member?(v4, {0, 0, 0, 0, 0, 0xFFFF, 0xCB00, 0x7107})
    refute AddressRange.member?(v4, {0, 0, 0, 0, 0, 0xFFFF, 0xCB00, 0x7207})
  end
end
