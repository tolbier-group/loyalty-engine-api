defmodule LoyaltyEngine.PartnersTest do
  # Registering runs in a database transaction, with the partner's endpoint.
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox

  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Partner
  alias LoyaltyEngine.Partners.PartnerCatalogMock
  alias LoyaltyEngine.Partners.PartnerFetcherMock
  alias LoyaltyEngine.Partners.PartnerRegistrarMock
  alias LoyaltyEngine.Partners.RegistrationNotifierMock

  setup :verify_on_exit!

  @partner %Partner{public_id: "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b", name: "Acme"}

  test "[BE_7_6] rejects an invalid name without reaching the store, and passes on a taken one" do
    assert Partners.register(%{name: " "}) == {:error, {:invalid, %{name: :required}}}

    assert Partners.register(%{name: String.duplicate("a", 101)}) ==
             {:error, {:invalid, %{name: :too_long}}}

    expect(PartnerRegistrarMock, :register, fn _changeset -> {:error, :name_taken} end)
    assert Partners.register(%{name: "Acme"}) == {:error, :name_taken}
  end

  test "[BE_7_6] fetches a partner by public id, and an id that is not a UUID is not found" do
    expect(PartnerFetcherMock, :fetch, fn "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b" ->
      {:ok, @partner}
    end)

    assert Partners.fetch_partner("4C2A1F1E-3B5D-4E6F-8A9B-0C1D2E3F4A5B") == {:ok, @partner}
    assert Partners.fetch_partner("42") == {:error, :not_found}
  end

  test "[BE_7_6] names the demo partner that owns the demo program" do
    assert {:ok, _uuid} = Ecto.UUID.cast(Partners.demo_partner_id())
  end

  describe "the operator's views of partners" do
    test "[BE_7_10] lists every partner of a valid page and rejects an invalid one" do
      partner = %Partner{public_id: Ecto.UUID.generate(), name: "Acme"}

      expect(PartnerCatalogMock, :list, fn %{number: 2, size: 5} ->
        %{entries: [partner], total: 6}
      end)

      assert {:ok, %{entries: [^partner], total: 6, page: %{number: 2}}} =
               Partners.list_partners(%{number: 2, size: 5})

      assert Partners.list_partners(%{number: 0}) == {:error, :invalid_page}
    end

    test "[BE_7_10] finds the partners of some ids, by id, skipping ids that are not UUIDs" do
      id = Ecto.UUID.generate()
      partner = %Partner{public_id: id, name: "Acme"}
      expect(PartnerCatalogMock, :list_by_ids, fn [^id] -> [partner] end)

      assert Partners.list_partners_by_ids([id, "42", id]) == %{id => partner}
    end
  end

  test "[BE_7_18] counts the partners of the platform" do
    expect(PartnerCatalogMock, :count, fn -> 3 end)

    assert Partners.count_partners() == 3
  end

  test "[BE_8_7] registers a partner with a trimmed name, and tells the notifier, so it gets its endpoint" do
    expect(PartnerRegistrarMock, :register, fn %Ecto.Changeset{valid?: true} = changeset ->
      assert Ecto.Changeset.get_field(changeset, :name) == "Acme"
      {:ok, @partner}
    end)

    expect(RegistrationNotifierMock, :notify, fn @partner -> :ok end)

    assert Partners.register(%{name: " Acme "}) == {:ok, @partner}
  end
end
