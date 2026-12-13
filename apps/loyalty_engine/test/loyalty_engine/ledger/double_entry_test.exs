defmodule LoyaltyEngine.Ledger.DoubleEntryTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Ledger.Account
  alias LoyaltyEngine.Ledger.DoubleEntry
  alias LoyaltyEngine.Ledger.Entry
  alias LoyaltyEngine.Ledger.MovementRequest
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Ledger.Transaction

  @system 1
  @member 2

  defp request(type), do: %MovementRequest{type: type, currency: "PTS", amount: 30}

  defp sum(entries), do: entries |> Enum.map(& &1.amount) |> Enum.sum()

  test "[BE_8_12] an earn moves points from the system account to the member's, and credits it" do
    {entries, balance_changes} = DoubleEntry.movement(request(:earn), @system, @member)

    assert entries == [
             %{account_id: @system, currency: "PTS", amount: -30},
             %{account_id: @member, currency: "PTS", amount: 30}
           ]

    assert sum(entries) == 0
    assert balance_changes == [{@member, 30}]
  end

  test "[BE_8_12] a redemption moves points from the member's account to the system's, and debits it" do
    {entries, balance_changes} = DoubleEntry.movement(request(:redeem), @system, @member)

    assert entries == [
             %{account_id: @system, currency: "PTS", amount: 30},
             %{account_id: @member, currency: "PTS", amount: -30}
           ]

    assert sum(entries) == 0
    assert balance_changes == [{@member, -30}]
  end

  test "[BE_8_12] a reversal records the opposite entries, and changes only member balances" do
    program = %Program{currency: "PTS"}

    original = %Transaction{
      entries: [
        %Entry{
          account_id: @system,
          amount: 30,
          account: %Account{kind: :redemption, program: program}
        },
        %Entry{
          account_id: @member,
          amount: -30,
          account: %Account{kind: :member, program: program}
        }
      ]
    }

    {entries, balance_changes} = DoubleEntry.reversal(original)

    assert entries == [
             %{account_id: @system, currency: "PTS", amount: -30},
             %{account_id: @member, currency: "PTS", amount: 30}
           ]

    assert sum(entries) == 0
    assert balance_changes == [{@member, 30}]
  end
end
