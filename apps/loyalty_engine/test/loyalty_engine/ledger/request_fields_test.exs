defmodule LoyaltyEngine.Ledger.RequestFieldsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Ledger.RequestFields

  @uuid "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"

  test "[BE_6_19] parses a valid request whose id is a UUID" do
    request = %{transaction_id: @uuid}

    assert RequestFields.parse({:ok, request}, :transaction_id, :transaction_not_found) ==
             {:ok, request}
  end

  test "[BE_6_19] reports validation errors before a malformed id" do
    assert RequestFields.parse({:error, %{reason: :required}}, :transaction_id, :not_found) ==
             {:error, {:invalid, %{reason: :required}}}
  end

  test "[BE_6_19] reports an id that is not a UUID with the given reason" do
    assert RequestFields.parse({:ok, %{wallet_id: "42"}}, :wallet_id, :wallet_not_found) ==
             {:error, :wallet_not_found}
  end
end
