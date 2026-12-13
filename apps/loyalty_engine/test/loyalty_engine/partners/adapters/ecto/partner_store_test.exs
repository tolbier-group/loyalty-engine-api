defmodule LoyaltyEngine.Partners.Adapters.Ecto.PartnerStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.Partners.Partner

  test "[BE_7_6] registers a partner and rejects a name taken in any case" do
    assert {:ok, %Partner{public_id: id, name: "Acme"}} =
             PartnerStore.register(Partner.create_changeset(%{name: "Acme"}))

    assert {:ok, %Partner{name: "Acme"}} = PartnerStore.fetch(id)

    assert {:error, :name_taken} =
             PartnerStore.register(Partner.create_changeset(%{name: "ACME"}))
  end

  test "[BE_7_6] fetches the demo partner, and an unknown one is not found" do
    assert {:ok, %Partner{name: "Demo partner"}} =
             PartnerStore.fetch(LoyaltyEngine.Partners.demo_partner_id())

    assert PartnerStore.fetch(Ecto.UUID.generate()) == {:error, :not_found}
  end

  test "[BE_7_10] lists every partner one page at a time, in the order of registration" do
    {:ok, acme} = PartnerStore.register(Partner.create_changeset(%{name: "Catalog Acme"}))
    {:ok, _globex} = PartnerStore.register(Partner.create_changeset(%{name: "Catalog Globex"}))

    assert %{entries: [demo, ^acme], total: 3} = PartnerStore.list(%Page{number: 1, size: 2})
    assert demo.public_id == LoyaltyEngine.Partners.demo_partner_id()

    assert %{entries: [%Partner{name: "Catalog Globex"}]} =
             PartnerStore.list(%Page{number: 2, size: 2})
  end

  test "[BE_7_10] lists the partners of some ids, ignoring unknown ones" do
    {:ok, acme} = PartnerStore.register(Partner.create_changeset(%{name: "Ids Acme"}))

    assert PartnerStore.list_by_ids([acme.public_id, Ecto.UUID.generate()]) == [acme]
  end

  test "[BE_7_18] counts every partner, the demo partner included" do
    {:ok, _acme} = PartnerStore.register(Partner.create_changeset(%{name: "Count Acme"}))

    assert PartnerStore.count() == 2
  end
end
