defmodule LoyaltyEngine.LedgerTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  # A partner's public id; the doubles check that each operation passes it on.
  @partner "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"

  import Mox

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Account
  alias LoyaltyEngine.Ledger.ActivitySummarizerMock
  alias LoyaltyEngine.Ledger.Discrepancy
  alias LoyaltyEngine.Ledger.Entry
  alias LoyaltyEngine.Ledger.LedgerOverviewMock
  alias LoyaltyEngine.Ledger.LedgerReconcilerMock
  alias LoyaltyEngine.Ledger.MemberMovement
  alias LoyaltyEngine.Ledger.Program
  alias LoyaltyEngine.Ledger.ProgramCreatorMock
  alias LoyaltyEngine.Ledger.ProgramDirectoryMock
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Ledger.TransactionHistoryMock
  alias LoyaltyEngine.Ledger.Wallet
  alias LoyaltyEngine.Ledger.WalletDirectoryMock
  alias LoyaltyEngine.Ledger.WalletOpenerMock

  setup :verify_on_exit!

  test "[BE_5_6] returns not found for a wallet id that is not a UUID, without a lookup" do
    assert Ledger.fetch_wallet(@partner, "42") == {:error, :not_found}
  end

  test "[BE_5_6] returns not found for a member id that is not a UUID, without a lookup" do
    assert Ledger.list_wallets(@partner, "42", %{}) == {:error, :not_found}
  end

  test "[BE_5_6] rejects an invalid page without listing wallets" do
    assert Ledger.list_wallets(@partner, "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f", %{number: 0}) ==
             {:error, :invalid_page}
  end

  test "[BE_5_8] fetches a wallet by public id through the configured store" do
    wallet = %Wallet{public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"}

    expect(WalletDirectoryMock, :fetch, fn @partner, "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5" ->
      {:ok, wallet}
    end)

    assert Ledger.fetch_wallet(@partner, wallet.public_id) == {:ok, wallet}
  end

  test "[BE_5_8] lists the wallets of a member one page at a time" do
    wallet = %Wallet{public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"}

    expect(WalletDirectoryMock, :list_wallets_by_member, fn @partner,
                                                            "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f",
                                                            %Page{number: 1, size: 20} ->
      %{entries: [wallet], total: 1}
    end)

    assert Ledger.list_wallets(@partner, "6F1D5C7A-8F0C-4A7B-9D3E-0A1B2C3D4E5F", %{}) ==
             {:ok,
              %{
                entries: [wallet],
                total: 1,
                page: %Page{number: 1, size: 20},
                member_id: "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f"
              }}
  end

  test "[BE_5_8] opens a wallet for the public id of a member" do
    wallet = %Wallet{public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"}

    expect(WalletOpenerMock, :open, fn "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f" -> {:ok, wallet} end)

    assert Ledger.open_wallet("6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f") == {:ok, wallet}
  end

  test "[BE_5_8] lists the wallets of several members, with an empty list for a member without one" do
    with_wallet = "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f"
    without_wallet = "7a2e6d8b-9f1d-4b8c-8e4f-1b2c3d4e5f60"
    wallet = %Wallet{public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5", member_id: with_wallet}

    expect(WalletDirectoryMock, :list_wallets_by_members, fn @partner,
                                                             [^with_wallet, ^without_wallet] ->
      %{with_wallet => [wallet]}
    end)

    assert Ledger.list_wallets_by_members(@partner, [with_wallet, without_wallet]) ==
             %{with_wallet => [wallet], without_wallet => []}
  end

  test "[BE_6_12] reconciles through the configured store and returns its discrepancies" do
    discrepancy = %Discrepancy{kind: :balance_mismatch, expected: 0, actual: 5}
    expect(LedgerReconcilerMock, :reconcile, fn -> {:ok, [discrepancy]} end)

    assert Ledger.reconcile() == {:ok, [discrepancy]}
  end

  test "[BE_6_13] fetches a transaction through the configured store" do
    transaction = %Transaction{public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"}

    expect(
      TransactionHistoryMock,
      :fetch_transaction,
      fn @partner, "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5" ->
        {:ok, transaction}
      end
    )

    assert Ledger.fetch_transaction(@partner, transaction.public_id) == {:ok, transaction}
  end

  test "[BE_6_13] returns not found for a transaction id that is not a UUID, without a lookup" do
    assert Ledger.fetch_transaction(@partner, "42") == {:error, :not_found}
  end

  test "[BE_6_14] lists a wallet's transactions through the configured store with the page" do
    wallet_id = "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"

    expect(TransactionHistoryMock, :list_transactions, fn @partner,
                                                          ^wallet_id,
                                                          %Page{number: 2, size: 5} ->
      {:ok, %{entries: [], total: 5}}
    end)

    assert {:ok, %{entries: [], total: 5, page: %Page{number: 2}, wallet_id: ^wallet_id}} =
             Ledger.list_transactions(@partner, String.upcase(wallet_id), %{number: 2, size: 5})
  end

  test "[BE_6_14] rejects an invalid page or a wallet id that is not a UUID, without a lookup" do
    assert Ledger.list_transactions(@partner, "42", %{}) == {:error, :not_found}

    assert Ledger.list_transactions(@partner, "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5", %{number: 0}) ==
             {:error, :invalid_page}
  end

  describe "programs" do
    test "[BE_7_6] creates a program of the partner through the configured store" do
      expect(ProgramCreatorMock, :create, fn %Ecto.Changeset{valid?: true} = changeset ->
        {:ok, Ecto.Changeset.apply_changes(changeset)}
      end)

      assert {:ok, %Program{partner_id: @partner, name: "Acme Points", currency: "ACME"}} =
               Ledger.create_program(@partner, %{name: " Acme Points ", currency: "ACME"})
    end

    test "[BE_7_6] rejects an invalid program or partner id without reaching the store" do
      assert Ledger.create_program(@partner, %{name: "", currency: "acme"}) ==
               {:error, {:invalid, %{name: :required, currency: :invalid_format}}}

      assert Ledger.create_program("42", %{name: "Acme", currency: "ACME"}) ==
               {:error, :partner_not_found}
    end

    test "[BE_7_6] passes on a taken currency" do
      expect(ProgramCreatorMock, :create, fn _changeset -> {:error, :currency_taken} end)

      assert Ledger.create_program(@partner, %{name: "Acme", currency: "DEMO"}) ==
               {:error, :currency_taken}
    end

    test "[BE_7_6] lists the partner's programs one page at a time" do
      program = %Program{partner_id: @partner, currency: "ACME"}

      expect(ProgramDirectoryMock, :list_by_partner, fn @partner, %Page{number: 2, size: 5} ->
        %{entries: [program], total: 6}
      end)

      assert Ledger.list_programs(@partner, %{number: 2, size: 5}) ==
               {:ok, %{entries: [program], total: 6, page: %Page{number: 2, size: 5}}}

      assert Ledger.list_programs(@partner, %{number: 0}) == {:error, :invalid_page}
    end
  end

  describe "the operator's views of the ledger" do
    test "[BE_7_10] lists the programs of partners, [] for one without any" do
      [acme, empty] = [Ecto.UUID.generate(), Ecto.UUID.generate()]
      program = %Program{currency: "ACME"}

      expect(LedgerOverviewMock, :list_programs_by_partners, fn [^acme, ^empty] ->
        %{acme => [program]}
      end)

      assert Ledger.list_programs_by_partners([acme, empty]) == %{acme => [program], empty => []}
    end

    test "[BE_7_10] lists the wallets of members in every program, [] for one without any" do
      [ada, lin] = [Ecto.UUID.generate(), Ecto.UUID.generate()]
      wallet = %Wallet{member_id: ada, accounts: []}

      expect(LedgerOverviewMock, :list_wallets_by_members, fn [
                                                                ^ada,
                                                                ^lin
                                                              ] ->
        %{ada => [wallet]}
      end)

      assert Ledger.list_wallets_in_every_program([ada, lin]) == %{ada => [wallet], lin => []}
    end
  end

  test "[BE_7_18] sums the points of every program of the platform" do
    totals = [%{program: %Program{currency: "ACME"}, earned: 40, redeemed: 30, outstanding: 10}]
    expect(LedgerOverviewMock, :platform_totals, fn -> totals end)

    assert Ledger.summarize_platform() == totals
  end

  test "[BE_7_26] lists the partner's transactions through the configured store with the page" do
    expect(TransactionHistoryMock, :list_partner_transactions, fn @partner,
                                                                  %Page{number: 2, size: 5} ->
      {:ok, %{entries: [], total: 5}}
    end)

    assert {:ok, %{entries: [], total: 5, page: %Page{number: 2, size: 5}}} =
             Ledger.list_partner_transactions(@partner, %{number: 2, size: 5})
  end

  test "[BE_7_26] rejects an invalid page of the partner's transactions without a lookup" do
    assert Ledger.list_partner_transactions(@partner, %{number: 0}) == {:error, :invalid_page}
  end

  test "[BE_8_13] summarizes the partner's activity by program, without its transactions" do
    partner = Ecto.UUID.generate()
    totals = [%{program: %Program{currency: "ACME"}, earned: 40, redeemed: 30, outstanding: 10}]
    expect(ActivitySummarizerMock, :totals_by_program, fn ^partner -> totals end)

    assert Ledger.summarize_activity(partner) == %{programs: totals}
  end

  test "[BE_9_6] lists the members' movements with their own signed amount and program" do
    [first, second, _other] = ids = for _member <- 1..3, do: Ecto.UUID.generate()
    program = %Program{name: "Acme Points", currency: "ACME"}

    member_entries =
      for {id, amount} <- Enum.zip(ids, [-20, 5, 99]),
          do: %Entry{
            amount: amount,
            account: %Account{program: program, wallet: %Wallet{member_id: id}}
          }

    system_entry = %Entry{amount: -84, account: %Account{program: program, wallet: nil}}

    transaction = %Transaction{
      public_id: "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5",
      type: :reversal,
      reason: "refund",
      inserted_at: ~U[2026-12-10 10:00:00.000000Z],
      entries: [system_entry | Enum.reverse(member_entries)]
    }

    page = %Page{number: 1, size: 20}

    expect(TransactionHistoryMock, :list_member_transactions, fn [^first, ^second], ^page ->
      {:ok, %{entries: [transaction], total: 1}}
    end)

    assert Ledger.list_member_transactions([first, second], %{}) ==
             {:ok,
              %{
                entries: [
                  %MemberMovement{
                    public_id: transaction.public_id,
                    type: :reversal,
                    amount: -15,
                    program: program,
                    reason: "refund",
                    inserted_at: transaction.inserted_at
                  }
                ],
                total: 1,
                page: page
              }}
  end

  test "[BE_10_13] looks up the public id of a member's wallet" do
    member = "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f"
    wallet = "0b9e2d4c-1a2b-4c3d-8e9f-a0b1c2d3e4f5"

    expect(WalletDirectoryMock, :fetch_id, fn ^member -> {:ok, wallet} end)
    assert Ledger.fetch_wallet_id(member) == {:ok, wallet}

    expect(WalletDirectoryMock, :fetch_id, fn ^member -> {:error, :not_found} end)
    assert Ledger.fetch_wallet_id(member) == {:error, :not_found}
  end
end
