defmodule LoyaltyEngine.Ledger.Adapters.Ecto.WalletStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  # The programs these tests insert belong to the demo partner.
  @partner LoyaltyEngine.Partners.demo_partner_id()

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Ledger.Adapters.Ecto.OverviewStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Ledger.Wallet
  alias LoyaltyEngine.QueryLog

  @insert_wallet "INSERT INTO ledger.wallets (public_id, member_id, inserted_at) " <>
                   "VALUES (gen_random_uuid(), $1, now())"

  setup do
    %{member_id: insert_member!("ada.t12@example.com")}
  end

  test "[RM_5_2] rejects a second wallet for the same member", %{member_id: member_id} do
    assert {:ok, _wallet} = WalletStore.open(member_id)

    assert WalletStore.open(member_id) == {:error, :wallet_exists}
    assert count("ledger.wallets") == 1
  end

  test "[RM_5_6] fetches a wallet by public id", %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)

    assert WalletStore.fetch(@partner, wallet.public_id) == {:ok, wallet}
  end

  test "[RM_5_6] returns not found for an unknown public id" do
    assert WalletStore.fetch(@partner, Ecto.UUID.generate()) == {:error, :not_found}
  end

  test "[RM_5_6] lists the wallets of a member with the total", %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)
    other_member_id = insert_member!("other.t12@example.com")
    {:ok, _other_wallet} = WalletStore.open(other_member_id)
    {:ok, page} = Page.new(%{})

    assert WalletStore.list_wallets_by_member(@partner, member_id, page) == %{
             entries: [wallet],
             total: 1
           }
  end

  test "[RM_5_6] returns no wallets after the last page", %{member_id: member_id} do
    {:ok, _wallet} = WalletStore.open(member_id)
    {:ok, page} = Page.new(%{number: 2, size: 1})

    assert WalletStore.list_wallets_by_member(@partner, member_id, page) == %{
             entries: [],
             total: 1
           }
  end

  test "[RM_5_6] lists the wallets of several members in one call", %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)
    other_member_id = insert_member!("other.t12@example.com")
    {:ok, other_wallet} = WalletStore.open(other_member_id)
    member_without_wallet = insert_member!("none.t12@example.com")

    assert WalletStore.list_wallets_by_members(@partner, [
             member_id,
             other_member_id,
             member_without_wallet
           ]) ==
             %{member_id => [wallet], other_member_id => [other_wallet]}
  end

  describe "wallets table constraints by the member's public id" do
    test "[RM_5_6] reject a wallet for a member that does not exist" do
      assert error_code(@insert_wallet, [Ecto.UUID.dump!(Ecto.UUID.generate())]) ==
               :foreign_key_violation
    end

    test "[RM_5_6] reject deleting a member that has a wallet", %{member_id: member_id} do
      assert {:ok, _wallet} = WalletStore.open(member_id)

      assert error_code("DELETE FROM members.members WHERE public_id = $1", [
               Ecto.UUID.dump!(member_id)
             ]) ==
               :restrict_violation
    end
  end

  test "[RM_6_13] opens a wallet with a public id and no accounts", %{member_id: member_id} do
    assert {:ok, %Wallet{public_id: public_id, accounts: []}} = WalletStore.open(member_id)
    assert {:ok, _} = Ecto.UUID.cast(public_id)
    assert count("ledger.wallets") == 1
  end

  test "[RM_6_13] fetches and lists wallets with their accounts and programs",
       %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)
    %{rows: [[wallet_id]]} = Repo.query!("SELECT id FROM ledger.wallets")
    program_id = insert_program!("ACME")
    insert_member_account!(program_id, wallet_id, 40)

    assert {:ok, %Wallet{accounts: [account]}} = WalletStore.fetch(@partner, wallet.public_id)
    assert {account.balance, account.program.currency} == {40, "ACME"}

    {:ok, page} = Page.new(%{})

    assert %{entries: [%Wallet{accounts: [^account]}]} =
             WalletStore.list_wallets_by_member(@partner, member_id, page)

    assert %{^member_id => [%Wallet{accounts: [^account]}]} =
             WalletStore.list_wallets_by_members(@partner, [member_id])
  end

  test "[RM_7_6] shows only the accounts of the partner's programs", %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)
    %{rows: [[wallet_id]]} = Repo.query!("SELECT id FROM ledger.wallets")
    insert_member_account!(insert_program!("ACME"), wallet_id, 40)
    other = insert_partner!("Other partner")
    insert_member_account!(insert_program!("OTHER", other), wallet_id, 7)
    {:ok, page} = Page.new(%{})

    assert {:ok, %Wallet{accounts: [account]}} = WalletStore.fetch(@partner, wallet.public_id)
    assert account.program.currency == "ACME"
    assert {:ok, %Wallet{accounts: [theirs]}} = WalletStore.fetch(other, wallet.public_id)
    assert theirs.program.currency == "OTHER"

    assert %{entries: [%Wallet{accounts: [^account]}]} =
             WalletStore.list_wallets_by_member(@partner, member_id, page)

    assert %{^member_id => [%Wallet{accounts: [^theirs]}]} =
             WalletStore.list_wallets_by_members(other, [member_id])
  end

  test "[RM_7_10] lists the wallets of members with the accounts of every partner's programs" do
    other = insert_partner!("Overview Globex")
    member_id = insert_member!("overview.t12@example.com")
    wallet_id = insert_wallet!(member_id)
    insert_member_account!(insert_program!("OVDEMO"), wallet_id, 5)
    insert_member_account!(insert_program!("OVGLOB", other), wallet_id, 7)

    assert %{^member_id => [wallet]} = OverviewStore.list_wallets_by_members([member_id])

    assert wallet.accounts |> Enum.map(&{&1.program.currency, &1.balance}) ==
             [{"OVDEMO", 5}, {"OVGLOB", 7}]
  end

  test "[RM_10_13] looks up only the public id of a member's wallet", %{member_id: member_id} do
    {:ok, wallet} = WalletStore.open(member_id)
    {:ok, _other} = WalletStore.open(insert_member!("other.t12@example.com"))

    assert QueryLog.sources(fn ->
             assert WalletStore.fetch_id(member_id) == {:ok, wallet.public_id}
           end) == ["wallets"]

    assert WalletStore.fetch_id(Ecto.UUID.generate()) == {:error, :not_found}
  end
end
