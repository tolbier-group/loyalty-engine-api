defmodule Mix.Tasks.LoyaltyEngine.CreatePartnerTest do
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints, only: [count: 1]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias Mix.Tasks.LoyaltyEngine.CreatePartner

  setup do
    # A registered partner gets its webhook endpoint (step 8.7).
    LoyaltyEngine.DataCase.stub_webhooks()
    # The onboarding records the release's audit entry (D57).
    LoyaltyEngine.DataCase.stub_audit_log()
    stub_with_adapter(PartnerStore)
    stub_with_adapter(ProgramStore)
    stub_with_adapter(UserStore)
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "[BE_7_6] creates a partner with its first program" do
    CreatePartner.run(["Acme", "--currency", "ACME", "--program", "Acme Points"])

    assert_received {:mix_shell, :info, ["Created the partner Acme (" <> rest]}
    [partner_id, _tail] = String.split(rest, ") ", parts: 2)

    assert {:ok, %{entries: [program]}} = Ledger.list_programs(partner_id, %{})
    assert {program.name, program.currency} == {"Acme Points", "ACME"}
  end

  test "[BE_7_6] names the program after the partner by default" do
    CreatePartner.run(["Acme", "--currency", "ACME"])

    assert_received {:mix_shell, :info, ["Created the partner Acme (" <> _rest]}
    assert count("ledger.programs") == 2
  end

  test "[BE_7_6] creates nothing when the currency is taken, and reports the usage" do
    assert_raise Mix.Error, "The currency is already used by another program", fn ->
      CreatePartner.run(["Acme", "--currency", "DEMO"])
    end

    assert count("partners.partners") == 1

    assert_raise Mix.Error, ~r/Usage: mix loyalty_engine.create_partner NAME --currency/, fn ->
      CreatePartner.run(["Acme"])
    end
  end

  test "[BE_7_13] creates the partner's first user with --user, without emailing them" do
    CreatePartner.run(["Acme", "--currency", "ACME", "--user", "grace@acme.com"])

    assert_received {:mix_shell, :info, [message]}
    assert message =~ "and its user grace@acme.com"
    assert count("identity.users") == 1
  end

  test "[BE_7_13] creates nothing when the user's email is taken" do
    CreatePartner.run(["Acme", "--currency", "ACME", "--user", "grace@acme.com"])

    assert_raise Mix.Error, "The email is already used by another user", fn ->
      CreatePartner.run(["Globex", "--currency", "GLOB", "--user", "grace@acme.com"])
    end

    assert count("partners.partners") == 2
  end

  test "[BE_11_29] records the onboarding in the audit log as the release" do
    test = self()

    stub(EntryRecorderMock, :insert_entry, fn entry ->
      send(test, {:entry, entry})
      :ok
    end)

    CreatePartner.run(["Acme", "--currency", "ACME"])

    {:system, id, "release"} = Actor.release()

    assert_received {:entry,
                     %{
                       action: :partner_onboarded,
                       actor_type: :system,
                       actor_id: ^id,
                       actor_label: "release"
                     }}
  end
end
