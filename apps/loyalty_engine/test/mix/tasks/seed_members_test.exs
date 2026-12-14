defmodule Mix.Tasks.LoyaltyEngine.SeedMembersTest do
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints, only: [insert_partner!: 1]

  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias Mix.Tasks.LoyaltyEngine.SeedMembers

  setup do
    stub_with_adapter(MemberStore)
    stub_with_adapter(EntryStore)
    stub_with_adapter(WalletStore)
    stub_with_adapter(PartnerStore)
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "[BE_11_14] reports the usage without a partner or with an invalid count" do
    partner = Partners.demo_partner_id()

    for args <- [
          [],
          ["--count", "3"],
          ["--partner", partner, "--count", "0"],
          ["--partner", partner, "--count", "x"],
          ["--partner", partner, "extra"]
        ] do
      assert_raise Mix.Error, ~r/Usage: mix loyalty_engine.seed_members --partner/, fn ->
        SeedMembers.run(args)
      end
    end
  end

  test "[BE_11_14] seeds fake customers of the given partner and creates only the missing ones again" do
    acme = insert_partner!("Acme")
    SeedMembers.run(["--partner", acme, "--count", "3"])

    assert_received {:mix_shell, :info, ["Created 3 fake members; 0 already existed"]}

    assert {:ok, %{entries: members, total: 3}} = Members.list_members(acme, %{})

    assert Enum.map(members, & &1.member.email) ==
             ~w(member-001@example.com member-002@example.com member-003@example.com)

    assert Enum.map(members, & &1.customer_reference) == ~w(fake-001 fake-002 fake-003)

    assert {:ok, %{total: 0}} = Members.list_members(Partners.demo_partner_id(), %{})

    SeedMembers.run(["--partner", acme, "--count", "5"])

    assert_received {:mix_shell, :info, ["Created 2 fake members; 3 already existed"]}
  end

  test "[BE_11_14] refuses a partner that does not exist" do
    for partner <- [Ecto.UUID.generate(), "not-a-uuid"] do
      assert_raise Mix.Error, "The partner does not exist", fn ->
        SeedMembers.run(["--partner", partner])
      end
    end
  end
end
