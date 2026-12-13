defmodule LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Ledger.Adapters.Ecto.OverviewStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Ledger.Program

  setup do
    %{partner: insert_partner!("Acme")}
  end

  defp changeset(partner, currency),
    do: Program.create_changeset(partner, %{name: "Acme Points", currency: currency})

  test "[BE_7_6] creates a program of the partner with its system accounts", %{partner: partner} do
    assert {:ok, %Program{partner_id: ^partner, currency: "ACME"} = program} =
             ProgramStore.create(changeset(partner, "ACME"))

    %{rows: kinds} =
      Repo.query!("SELECT kind FROM ledger.accounts WHERE program_id = $1 ORDER BY kind", [
        program.id
      ])

    assert kinds == [["issuance"], ["redemption"]]
  end

  test "[BE_7_6] rejects a currency of any partner's program, creating nothing", %{
    partner: partner
  } do
    assert {:error, :currency_taken} = ProgramStore.create(changeset(partner, "DEMO"))
    assert count("ledger.programs") == 1
  end

  test "[BE_7_6] lists only the partner's programs, with the total", %{partner: partner} do
    {:ok, acme} = ProgramStore.create(changeset(partner, "ACME"))
    {:ok, page} = Page.new(%{})

    assert %{entries: [^acme], total: 1} = ProgramStore.list_by_partner(partner, page)

    assert %{entries: [%Program{currency: "DEMO"}], total: 1} =
             ProgramStore.list_by_partner(LoyaltyEngine.Partners.demo_partner_id(), page)
  end

  test "[BE_7_10] lists the programs of some partners, by partner", %{partner: partner} do
    other = insert_partner!("Program Globex")
    {:ok, acme} = ProgramStore.create(changeset(partner, "PSACME"))
    {:ok, globex} = ProgramStore.create(changeset(other, "PSGLOB"))
    empty = insert_partner!("Program Empty")

    assert OverviewStore.list_programs_by_partners([partner, other, empty]) == %{
             partner => [acme],
             other => [globex]
           }
  end
end
