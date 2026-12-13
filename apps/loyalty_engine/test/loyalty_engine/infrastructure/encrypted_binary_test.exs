defmodule LoyaltyEngine.Infrastructure.EncryptedBinaryTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Infrastructure.EncryptedBinary

  test "[BE_8_2] loads back what it dumps, stored without the plaintext" do
    {:ok, stored} = EncryptedBinary.dump("whsec_secret")

    refute stored =~ "whsec_secret"
    assert EncryptedBinary.load(stored) == {:ok, "whsec_secret"}
  end

  test "[BE_8_2] encrypts the same value differently each time, with a fresh IV" do
    {:ok, first} = EncryptedBinary.dump("whsec_secret")
    {:ok, second} = EncryptedBinary.dump("whsec_secret")

    assert first != second
    assert binary_part(first, 1, 12) != binary_part(second, 1, 12)
  end

  test "[BE_8_2] rejects a stored value that was altered, or is not of its format" do
    {:ok, <<version, iv::binary-size(12), tag::binary-size(16), ciphertext::binary>>} =
      EncryptedBinary.dump("whsec_secret")

    <<first, rest::binary>> = ciphertext
    flipped = <<version, iv::binary, tag::binary, Bitwise.bxor(first, 1), rest::binary>>

    assert EncryptedBinary.load(flipped) == :error
    assert EncryptedBinary.load(<<2, iv::binary, tag::binary, ciphertext::binary>>) == :error
    assert EncryptedBinary.load("short") == :error
  end

  test "[BE_8_2] casts and dumps only binaries" do
    assert EncryptedBinary.cast("whsec_secret") == {:ok, "whsec_secret"}
    assert EncryptedBinary.cast(42) == :error
    assert EncryptedBinary.dump(nil) == :error
  end
end
