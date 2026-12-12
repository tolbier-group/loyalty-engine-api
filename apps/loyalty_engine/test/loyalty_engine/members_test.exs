defmodule LoyaltyEngine.MembersTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import ExUnit.CaptureLog
  import Mox

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Ledger.Wallet
  alias LoyaltyEngine.Ledger.WalletOpenerMock
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Enrolment
  alias LoyaltyEngine.Members.EnrolmentNotifierMock
  alias LoyaltyEngine.Members.Member
  alias LoyaltyEngine.Members.MemberCatalogMock
  alias LoyaltyEngine.Members.MemberDirectoryMock
  alias LoyaltyEngine.Members.MemberEnrollerMock
  alias LoyaltyEngine.Partners.Partner
  alias LoyaltyEngine.Partners.PartnerFetcherMock

  setup :verify_on_exit!

  @partner_id "4c2a1f1e-3b5d-4e6f-8a9b-0c1d2e3f4a5b"
  @partner %Partner{public_id: @partner_id, name: "Acme"}
  @member %Member{
    id: 7,
    public_id: "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f",
    email: "ada.t17@example.com"
  }
  @enrolment %Enrolment{
    id: 3,
    partner_id: @partner_id,
    member: @member,
    customer_reference: "C-1",
    name: "Ada Lovelace"
  }
  @attrs %{customer_reference: " C-1 ", name: " Ada Lovelace ", email: "ada.t17@example.com"}

  defp expect_partner,
    do: expect(PartnerFetcherMock, :fetch, fn @partner_id -> {:ok, @partner} end)

  defp expect_link(link),
    do:
      expect(MemberEnrollerMock, :link_member, fn "ada.t17@example.com" ->
        {:ok, @member, link}
      end)

  defp expect_enrol do
    expect(MemberEnrollerMock, :enrol, fn %Ecto.Changeset{changes: changes}, @member ->
      assert changes == %{
               customer_reference: "C-1",
               name: "Ada Lovelace",
               email: "ada.t17@example.com"
             }

      {:ok, @enrolment}
    end)
  end

  test "[RM_7_7] returns validation errors without starting a transaction" do
    expect_partner()

    assert Members.enrol(@partner_id, %{name: "", email: "ada"}) ==
             {:error,
              {:invalid,
               %{customer_reference: :required, name: :required, email: :invalid_format}}}
  end

  test "[RM_7_7] rejects an unknown partner, or an id that is not a UUID, without enrolling" do
    expect(PartnerFetcherMock, :fetch, fn @partner_id -> {:error, :not_found} end)

    assert Members.enrol(@partner_id, @attrs) == {:error, :partner_not_found}
    assert Members.enrol("42", @attrs) == {:error, :partner_not_found}
  end

  test "[RM_7_7] enrols a new member, opens their wallet, and notifies them" do
    expect_partner()
    expect_link(:created)

    expect(WalletOpenerMock, :open, fn "6f1d5c7a-8f0c-4a7b-9d3e-0a1b2c3d4e5f" ->
      {:ok, %Wallet{}}
    end)

    expect_enrol()
    expect(EnrolmentNotifierMock, :notify, fn @enrolment, "Acme" -> :ok end)

    assert Members.enrol(@partner_id, @attrs) == {:ok, @enrolment}
  end

  test "[RM_7_7] links an existing member without opening another wallet" do
    expect_partner()
    expect_link(:existing)
    expect_enrol()
    expect(EnrolmentNotifierMock, :notify, fn @enrolment, "Acme" -> :ok end)

    assert Members.enrol(@partner_id, @attrs) == {:ok, @enrolment}
  end

  test "[RM_7_7] sends no notice with notify: false" do
    expect_partner()
    expect_link(:existing)
    expect_enrol()

    assert Members.enrol(@partner_id, @attrs, notify: false) == {:ok, @enrolment}
  end

  test "[RM_7_7] enrols even when the notice fails, and logs it" do
    expect_partner()
    expect_link(:existing)
    expect_enrol()
    expect(EnrolmentNotifierMock, :notify, fn _enrolment, _name -> {:error, :timeout} end)

    log =
      capture_log(fn -> assert Members.enrol(@partner_id, @attrs) == {:ok, @enrolment} end)

    assert log =~ "could not send an enrolment notice: :timeout"
  end

  test "[RM_7_7] returns the store error and sends no notice when the enrolment is rejected" do
    expect_partner()
    expect_link(:existing)
    expect(MemberEnrollerMock, :enrol, fn _changeset, @member -> {:error, :already_enrolled} end)

    assert Members.enrol(@partner_id, @attrs) == {:error, :already_enrolled}
  end

  test "[RM_7_7] rejects an invalid page without reading members" do
    assert Members.list_members(@partner_id, %{size: 101}) == {:error, :invalid_page}
  end

  test "[RM_7_7] lists the partner's enrolments of the requested page" do
    expect(MemberDirectoryMock, :list_enrolments, fn @partner_id, %Page{number: 2, size: 5} ->
      %{entries: [@enrolment], total: 6}
    end)

    assert Members.list_members(@partner_id, %{number: 2, size: 5}) ==
             {:ok, %{entries: [@enrolment], total: 6, page: %Page{number: 2, size: 5}}}
  end

  test "[RM_7_7] fetches the partner's enrolment of a member by public id" do
    expect(MemberDirectoryMock, :fetch_enrolment, fn @partner_id, member_id
                                                     when member_id == @member.public_id ->
      {:ok, @enrolment}
    end)

    assert Members.fetch_member(@partner_id, @member.public_id) == {:ok, @enrolment}
  end

  test "[RM_7_7] returns not found for an id that is not a UUID, without reading members" do
    assert Members.fetch_member(@partner_id, "42") == {:error, :not_found}
  end

  describe "the operator's views of members" do
    test "[RM_7_10] lists every member of a valid page and rejects an invalid one" do
      member = %Member{
        public_id: Ecto.UUID.generate(),
        email: "ada.t17@example.com",
        enrolments: []
      }

      expect(MemberCatalogMock, :list_members, fn %{number: 1}, %{} ->
        %{entries: [member], total: 1}
      end)

      assert {:ok, %{entries: [^member], total: 1}} = Members.list_all_members(%{})
      assert Members.list_all_members(%{size: 0}) == {:error, :invalid_page}
    end

    test "[RM_7_10] fetches any member, and an id that is not a UUID is not found" do
      id = Ecto.UUID.generate()
      expect(MemberCatalogMock, :fetch_member, fn ^id -> {:error, :not_found} end)

      assert Members.fetch_any_member(id) == {:error, :not_found}
      assert Members.fetch_any_member("42") == {:error, :not_found}
    end

    test "[RM_7_10] counts the enrolments of partners, 0 for one without any" do
      [acme, empty] = [Ecto.UUID.generate(), Ecto.UUID.generate()]
      expect(MemberCatalogMock, :count_by_partners, fn [^acme, ^empty] -> %{acme => 3} end)

      assert Members.count_enrolments_by_partners([acme, empty]) == %{acme => 3, empty => 0}
    end
  end

  test "[RM_7_18] counts the members of the platform" do
    expect(MemberCatalogMock, :count_members, fn -> 7 end)

    assert Members.count_members() == 7
  end

  test "[RM_7_19] lists the members whose email contains a text, a page at a time" do
    member = %Member{
      public_id: Ecto.UUID.generate(),
      email: "ada.t17@example.com",
      enrolments: []
    }

    expect(MemberCatalogMock, :list_members, fn %{number: 2, size: 5}, %{email: "ADA"} ->
      %{entries: [member], total: 6}
    end)

    assert {:ok, %{entries: [^member], total: 6, page: %{number: 2}}} =
             Members.list_all_members(%{number: 2, size: 5}, %{email: "ADA"})
  end

  test "[RM_7_25] lists the members of a partner, and none for a partner id that is not a UUID" do
    partner_id = Ecto.UUID.generate()

    expect(MemberCatalogMock, :list_members, fn %{number: 1}, %{partner_id: ^partner_id} ->
      %{entries: [], total: 0}
    end)

    assert {:ok, %{entries: [], total: 0}} =
             Members.list_all_members(%{}, %{partner_id: partner_id})

    assert {:ok, %{entries: [], total: 0, page: %{number: 1}}} =
             Members.list_all_members(%{}, %{partner_id: "not-a-uuid"})
  end

  test "[RM_7_27] lists the partner's enrolments of some members, skipping ids that are not UUIDs" do
    expect(MemberDirectoryMock, :list_enrolments_of, fn @partner_id, [member_id]
                                                        when member_id == @member.public_id ->
      [@enrolment]
    end)

    assert Members.list_members_by_ids(@partner_id, [@member.public_id, "42"]) == [@enrolment]
  end

  test "[RM_10_3] fetches the member of a partner's customer reference, trimmed" do
    expect(MemberDirectoryMock, :fetch_enrolment_by_reference, fn @partner_id, "C-1" ->
      {:ok, @enrolment}
    end)

    assert Members.fetch_member_by_reference(@partner_id, " C-1 ") == {:ok, @enrolment}
  end

  test "[RM_10_3] finds no member for a partner or a reference of another type" do
    assert Members.fetch_member_by_reference("nope", "C-1") == {:error, :not_found}
    assert Members.fetch_member_by_reference(@partner_id, 1) == {:error, :not_found}
  end

  test "[RM_10_3] renames a partner's customer, or says why not" do
    expect(MemberEnrollerMock, :rename, fn %Ecto.Changeset{changes: %{name: "Grace"}} ->
      {:ok, %{@enrolment | name: "Grace"}}
    end)

    assert {:ok, %Enrolment{name: "Grace"}} = Members.rename(@enrolment, " Grace ")
    assert Members.rename(@enrolment, " ") == {:error, {:invalid, %{name: :required}}}

    assert Members.rename(@enrolment, String.duplicate("x", 101)) ==
             {:error, {:invalid, %{name: :too_long}}}
  end
end
