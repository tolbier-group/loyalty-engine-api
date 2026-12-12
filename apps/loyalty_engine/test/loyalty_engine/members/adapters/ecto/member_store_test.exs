defmodule LoyaltyEngine.Members.Adapters.Ecto.MemberStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.SqlConstraints

  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.Enrolment
  alias LoyaltyEngine.Members.Member
  alias LoyaltyEngine.Partners

  @insert_member "INSERT INTO members.members (public_id, email, inserted_at, updated_at) " <>
                   "VALUES (gen_random_uuid(), $1, now(), now())"

  defp enrol!(partner_id, reference, email) do
    {:ok, member, _link} = MemberStore.link_member(email)

    {:ok, enrolment} =
      partner_id
      |> Enrolment.enrolment_changeset(%{
        customer_reference: reference,
        name: "Ada",
        email: email
      })
      |> MemberStore.enrol(member)

    enrolment
  end

  describe "members table constraints" do
    setup do
      {:ok, member, :created} = MemberStore.link_member("ada.t14@example.com")
      %{member: member}
    end

    test "[RM_5_2] reject a member without an email" do
      assert error_code(@insert_member, [nil]) == :not_null_violation
    end

    test "[RM_5_2] reject an email that differs only in case" do
      assert error_code(@insert_member, ["Ada.t14@Example.com"]) == :unique_violation
    end

    test "[RM_5_2] reject a repeated public id", %{member: member} do
      assert error_code(
               "INSERT INTO members.members (public_id, email, inserted_at, updated_at) " <>
                 "VALUES ($1, 'copy.t14@example.com', now(), now())",
               [Ecto.UUID.dump!(member.public_id)]
             ) == :unique_violation
    end
  end

  describe "link_member/1" do
    test "[RM_7_7] creates a member with a public id for a new email" do
      assert {:ok, %Member{} = member, :created} = MemberStore.link_member("ada.t14@example.com")

      assert member.email == "ada.t14@example.com"
      assert is_integer(member.id)
      assert {:ok, _} = Ecto.UUID.cast(member.public_id)
      assert count("members.members") == 1
    end

    test "[RM_7_7] links the member with the same email, without regard to case" do
      {:ok, member, :created} = MemberStore.link_member("ada.t14@example.com")

      assert {:ok, linked, :existing} = MemberStore.link_member("ADA.t14@example.com")
      assert linked.id == member.id
      assert linked.email == "ada.t14@example.com"
      assert count("members.members") == 1
    end
  end

  describe "enrol/2" do
    setup do
      {:ok, member, :created} = MemberStore.link_member("ada.t14@example.com")
      %{member: member, other_partner: insert_partner!("Acme Store")}
    end

    defp changeset(partner_id, reference, email \\ "ada.t14@example.com"),
      do:
        Enrolment.enrolment_changeset(partner_id, %{
          customer_reference: reference,
          name: "Ada Lovelace",
          email: email
        })

    test "[RM_7_7] stores the partner's enrolment of the member", %{member: member} do
      partner = Partners.demo_partner_id()

      assert {:ok, %Enrolment{} = enrolment} =
               MemberStore.enrol(changeset(partner, "C-1"), member)

      assert %{partner_id: ^partner, customer_reference: "C-1", name: "Ada Lovelace"} = enrolment
      assert enrolment.member.public_id == member.public_id
      assert count("members.enrolments") == 1
    end

    test "[RM_7_7] rejects a customer reference the partner already uses", %{member: member} do
      partner = Partners.demo_partner_id()
      {:ok, _} = MemberStore.enrol(changeset(partner, "C-1"), member)
      {:ok, other, :created} = MemberStore.link_member("grace.t14@example.com")

      assert MemberStore.enrol(changeset(partner, "C-1", "grace.t14@example.com"), other) ==
               {:error, :customer_reference_taken}
    end

    test "[RM_7_7] rejects a second enrolment of the member by the same partner",
         %{member: member} do
      partner = Partners.demo_partner_id()
      {:ok, _} = MemberStore.enrol(changeset(partner, "C-1"), member)

      assert MemberStore.enrol(changeset(partner, "C-2"), member) == {:error, :already_enrolled}
    end

    test "[RM_7_7] lets two partners enrol the same member with the same reference",
         %{member: member, other_partner: other_partner} do
      assert {:ok, _} = MemberStore.enrol(changeset(Partners.demo_partner_id(), "C-1"), member)
      assert {:ok, _} = MemberStore.enrol(changeset(other_partner, "C-1"), member)

      assert count("members.enrolments") == 2
      assert count("members.members") == 1
    end
  end

  describe "enrolments table constraints" do
    setup do
      {:ok, member, :created} = MemberStore.link_member("ada.t14@example.com")
      %{member_id: member.id}
    end

    @insert_enrolment "INSERT INTO members.enrolments " <>
                        "(partner_id, member_id, customer_reference, name, inserted_at, updated_at) " <>
                        "VALUES ($1, $2, $3, $4, now(), now())"

    defp insert_enrolment(partner_id, member_id, reference, name),
      do: error_code(@insert_enrolment, [Ecto.UUID.dump!(partner_id), member_id, reference, name])

    test "[RM_7_7] reject an empty or too long customer reference or name", %{member_id: id} do
      partner = Partners.demo_partner_id()
      long = String.duplicate("a", 101)

      assert insert_enrolment(partner, id, "", "Ada") == :check_violation
      assert insert_enrolment(partner, id, long, "Ada") == :check_violation
      assert insert_enrolment(partner, id, "C-1", "") == :check_violation
      assert insert_enrolment(partner, id, "C-1", long) == :check_violation
    end

    test "[RM_7_7] reject an unknown partner", %{member_id: id} do
      assert insert_enrolment(Ecto.UUID.generate(), id, "C-1", "Ada") == :foreign_key_violation
    end
  end

  describe "list/2" do
    setup do
      partner = Partners.demo_partner_id()
      other_partner = insert_partner!("Acme Store")
      enrolments = for n <- 1..3, do: enrol!(partner, "C-#{n}", "member#{n}@example.com")
      enrol!(other_partner, "X-1", "member1.t14@example.com")

      %{partner: partner, enrolments: enrolments}
    end

    test "[RM_7_7] lists only the partner's enrolments, with their members, in a stable order",
         %{partner: partner, enrolments: enrolments} do
      {:ok, page} = Page.new(%{})

      assert %{entries: entries, total: 3} = MemberStore.list_enrolments(partner, page)
      assert Enum.map(entries, & &1.id) == Enum.map(enrolments, & &1.id)
      assert Enum.map(entries, & &1.member.email) == Enum.map(enrolments, & &1.member.email)
    end

    test "[RM_7_7] returns the requested page and the partner's total",
         %{partner: partner, enrolments: [_, _, third]} do
      {:ok, page} = Page.new(%{number: 2, size: 2})

      assert %{entries: [%Enrolment{id: id}], total: 3} =
               MemberStore.list_enrolments(partner, page)

      assert id == third.id
    end

    test "[RM_7_7] returns no entries after the last page", %{partner: partner} do
      {:ok, page} = Page.new(%{number: 3, size: 2})

      assert MemberStore.list_enrolments(partner, page) == %{entries: [], total: 3}
    end
  end

  describe "fetch/2" do
    test "[RM_7_7] fetches the partner's enrolment by the member's public id" do
      partner = Partners.demo_partner_id()
      enrolment = enrol!(partner, "C-1", "ada.t14@example.com")

      assert MemberStore.fetch_enrolment(partner, enrolment.member.public_id) == {:ok, enrolment}
    end

    test "[RM_7_27] lists the partner's enrolments of some members, leaving out the others" do
      partner = insert_partner!("Directory Acme")
      ada = enrol!(partner, "A-1", "ada.t14@directory.example")
      grace = enrol!(partner, "A-2", "grace.t14@directory.example")
      other = enrol!(insert_partner!("Directory Globex"), "G-1", "linus.t14@directory.example")

      ids = [ada.member.public_id, other.member.public_id, Ecto.UUID.generate()]
      assert MemberStore.list_enrolments_of(partner, ids) == [ada]
      assert MemberStore.list_enrolments_of(partner, []) == []
      refute grace in MemberStore.list_enrolments_of(partner, ids)
    end

    test "[RM_7_7] returns not found for a member of another partner or an unknown member" do
      enrolment = enrol!(insert_partner!("Acme Store"), "C-1", "ada.t14@example.com")

      assert MemberStore.fetch_enrolment(Partners.demo_partner_id(), enrolment.member.public_id) ==
               {:error, :not_found}

      assert MemberStore.fetch_enrolment(Partners.demo_partner_id(), Ecto.UUID.generate()) ==
               {:error, :not_found}
    end
  end

  describe "the catalog of every member" do
    test "[RM_7_10] lists every member with their enrolments, one page at a time" do
      acme = insert_partner!("Members Acme")
      globex = insert_partner!("Members Globex")
      enrol!(acme, "A-1", "ada.t14@catalog.example")
      enrol!(globex, "G-1", "ada.t14@catalog.example")
      enrol!(acme, "A-2", "grace.t14@catalog.example")

      assert %{entries: [ada], total: 2} =
               MemberStore.list_members(%Page{number: 1, size: 1}, %{})

      assert ada.email == "ada.t14@catalog.example"

      assert ada.enrolments |> Enum.map(& &1.partner_id) |> Enum.sort() ==
               Enum.sort([acme, globex])

      assert %{entries: [%Member{email: "grace.t14@catalog.example", enrolments: [_one]}]} =
               MemberStore.list_members(%Page{number: 2, size: 1}, %{})
    end

    test "[RM_7_10] fetches any member with their enrolments, or not found" do
      acme = insert_partner!("Fetch Acme")
      %Enrolment{member: member} = enrol!(acme, "A-1", "lin.t14@catalog.example")

      assert {:ok, %Member{enrolments: [%Enrolment{customer_reference: "A-1"}]}} =
               MemberStore.fetch_member(member.public_id)

      assert MemberStore.fetch_member(Ecto.UUID.generate()) == {:error, :not_found}
    end

    test "[RM_7_10] counts the enrolments of some partners" do
      acme = insert_partner!("Count Acme")
      empty = insert_partner!("Count Empty")
      enrol!(acme, "A-1", "one.t14@catalog.example")
      enrol!(acme, "A-2", "two.t14@catalog.example")

      assert MemberStore.count_by_partners([acme, empty]) == %{acme => 2}
    end
  end

  test "[RM_7_18] counts every member once, however many partners enrolled them" do
    acme = insert_partner!("Members Acme")
    globex = insert_partner!("Members Globex")
    enrol!(acme, "A-1", "ada.t14@count.example")
    enrol!(globex, "G-1", "ada.t14@count.example")
    enrol!(acme, "A-2", "lin.t14@count.example")

    assert MemberStore.count_members() == 2
  end

  test "[RM_7_19] finds members by a part of their email, in any case, counting only them" do
    acme = insert_partner!("Search Acme")
    enrol!(acme, "A-1", "ada.lovelace.t14@search.example")
    enrol!(acme, "A-2", "grace.t14@search.example")
    enrol!(acme, "A-3", "ada_99.t14@search.example")

    assert %{entries: [first], total: 2} =
             MemberStore.list_members(%Page{number: 1, size: 1}, %{email: "ADA"})

    assert first.email == "ada.lovelace.t14@search.example"
    assert [_enrolment] = first.enrolments

    assert %{entries: [%Member{email: "ada_99.t14@search.example"}], total: 1} =
             MemberStore.list_members(%Page{number: 1, size: 5}, %{email: "a_9"})

    assert %{entries: [], total: 0} =
             MemberStore.list_members(%Page{number: 1, size: 5}, %{email: "%"})
  end

  test "[RM_7_25] finds the members of a partner, with all their enrolments, and by email too" do
    acme = insert_partner!("Filter Acme")
    globex = insert_partner!("Filter Globex")
    enrol!(acme, "A-1", "ada.t14@filter.example")
    enrol!(globex, "G-1", "ada.t14@filter.example")
    enrol!(acme, "A-2", "grace.t14@filter.example")
    enrol!(globex, "G-2", "linus.t14@filter.example")

    assert %{entries: [first, second], total: 2} =
             MemberStore.list_members(%Page{number: 1, size: 5}, %{partner_id: acme})

    assert first.email == "ada.t14@filter.example" and length(first.enrolments) == 2
    assert second.email == "grace.t14@filter.example"

    assert %{entries: [%Member{email: "ada.t14@filter.example"}], total: 1} =
             MemberStore.list_members(%Page{number: 1, size: 5}, %{
               partner_id: globex,
               email: "ADA"
             })
  end

  describe "a partner's customer reference" do
    test "[RM_10_3] finds the partner's enrolment, with its member, and no other's" do
      partner = Partners.demo_partner_id()
      %Enrolment{id: id} = enrol!(partner, "C-1", "ada.t14@example.com")
      enrol!(insert_partner!("Acme Store"), "C-2", "ada.t14@example.com")

      assert {:ok, %Enrolment{id: ^id, member: %Member{email: "ada.t14@example.com"}}} =
               MemberStore.fetch_enrolment_by_reference(partner, "C-1")

      assert MemberStore.fetch_enrolment_by_reference(partner, "C-2") == {:error, :not_found}
    end

    test "[RM_10_3] renames the customer" do
      partner = Partners.demo_partner_id()

      changeset =
        partner |> enrol!("C-1", "ada.t14@example.com") |> Enrolment.name_changeset("Grace")

      assert {:ok, %Enrolment{name: "Grace"}} = MemberStore.rename(changeset)

      assert {:ok, %Enrolment{name: "Grace"}} =
               MemberStore.fetch_enrolment_by_reference(partner, "C-1")
    end
  end
end
