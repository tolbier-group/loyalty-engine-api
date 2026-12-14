defmodule LoyaltyEngine.Members.UseCases.EnrolMemberTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Ecto.Query, only: [from: 2]
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints
  import Mox
  import Swoosh.TestAssertions

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Infrastructure.Transaction
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Ledger.WalletOpenerMock
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

  setup :verify_on_exit!

  @actor {:user, "0b6f8a8e-2c1d-4f5e-9a7b-3c4d5e6f7a8b", "op@example.com"}

  setup do
    stub_with_adapter(MemberStore)
    stub_with_adapter(PartnerStore)
    stub_with_adapter(EnrolmentMailer)
    stub_with_adapter(EntryStore)
    :ok
  end

  defp ada(reference, email \\ "lin.t16@example.com"),
    do: %{customer_reference: reference, name: "Ada Lovelace", email: email}

  test "[BE_7_7] leaves no member or enrolment when the wallet cannot be opened" do
    expect(WalletOpenerMock, :open, fn _member_id -> {:error, :wallet_exists} end)

    assert Members.enrol(Partners.demo_partner_id(), ada("C-1"), @actor) ==
             {:error, :wallet_exists}

    assert count("members.members") == 0
    assert count("members.enrolments") == 0
    refute_email_sent()
  end

  test "[BE_7_7] a new member, their wallet, and the enrolment can be read back from both contexts" do
    stub_with_adapter(WalletStore)
    partner = Partners.demo_partner_id()

    assert {:ok, enrolment} = Members.enrol(partner, ada("C-1"), @actor)

    assert Members.fetch_member(partner, enrolment.member.public_id) == {:ok, enrolment}
    assert {:ok, %{entries: [^enrolment], total: 1}} = Members.list_members(partner, %{})

    assert {:ok, %{entries: [wallet], total: 1}} =
             Ledger.list_wallets(partner, enrolment.member.public_id, %{})

    assert wallet.accounts == []
  end

  test "[BE_7_7] emails the customer a notice naming the partner" do
    stub_with_adapter(WalletStore)
    acme = insert_partner!("Acme Enrolments")

    {:ok, _enrolment} = Members.enrol(acme, ada("A-9"), @actor)

    assert_email_sent(fn sent ->
      assert sent.to == [{"Ada Lovelace", "lin.t16@example.com"}]
      assert sent.subject == "Acme Enrolments enrolled you in its loyalty program"
      assert sent.text_body =~ "customer reference A-9"
    end)
  end

  test "[BE_7_7] rejects a NUL character and stores nothing" do
    assert Members.enrol(Partners.demo_partner_id(), %{ada("C-1") | name: "Ada\0"}, @actor) ==
             {:error, {:invalid, %{name: :invalid_format}}}

    assert count("members.members") == 0
  end

  test "[BE_7_21] inside a larger transaction, emails the notice only after it commits" do
    stub_with_adapter(WalletStore)
    partner = Partners.demo_partner_id()

    assert Transaction.run(fn ->
             {:ok, _enrolment} = Members.enrol(partner, ada("C-1"), @actor)
             refute_email_sent()
             {:error, :rolled_back}
           end) == {:error, :rolled_back}

    assert count("members.members") == 0
    refute_email_sent()

    assert {:ok, _enrolment} =
             Transaction.run(fn ->
               Members.enrol(partner, ada("C-2", "grace.t16@example.com"), @actor)
             end)

    assert_email_sent(to: {"Ada Lovelace", "grace.t16@example.com"})
  end

  test "[BE_11_1] two partners enrolling one person reach one member and its email, each seeing its part" do
    stub_with_adapter(WalletStore)
    demo = Partners.demo_partner_id()
    acme = insert_partner!("Acme Enrolments")

    {:ok, by_demo} = Members.enrol(demo, ada("C-1"), @actor)

    {:ok, by_acme} =
      Members.enrol(acme, %{ada("A-9", "LIN.t16@example.com") | name: "A. Lovelace"}, @actor)

    assert by_acme.member.public_id == by_demo.member.public_id
    assert count("members.members") == 1
    assert count("ledger.wallets") == 1

    assert {:ok, %{entries: [%{customer_reference: "C-1", name: "Ada Lovelace"}]}} =
             Members.list_members(demo, %{})

    assert {:ok, %{customer_reference: "A-9", name: "A. Lovelace", member: member}} =
             Members.fetch_member(acme, by_acme.member.public_id)

    assert member.email == "lin.t16@example.com"
    assert_email_sent(to: {"Ada Lovelace", "lin.t16@example.com"})
    assert_email_sent(to: {"A. Lovelace", "lin.t16@example.com"})
  end

  test "[BE_11_27] stores the enrolment and its audit entry together, even by the seed" do
    stub_with_adapter(WalletStore)
    partner = Partners.demo_partner_id()

    assert {:ok, enrolment} = Members.enrol(partner, ada("C-1"), Actor.seed())

    assert [
             %Entry{
               actor_type: :system,
               actor_id: "92869ea7-2f98-4aed-b7d7-85811bb4b1ab",
               actor_label: "seed"
             } = entry
           ] =
             entries_of(enrolment.member.public_id)

    assert entry.partner_id == partner
  end

  test "[BE_11_27] stores neither the enrolment nor its entry when the entry fails" do
    stub_with_adapter(WalletStore)
    expect(EntryRecorderMock, :insert_entry, fn _entry -> raise "the log is down" end)

    assert_raise RuntimeError, "the log is down", fn ->
      Members.enrol(Partners.demo_partner_id(), ada("C-1"), @actor)
    end

    assert count("members.enrolments") == 0
    assert count("members.members") == 0
  end

  # Other tests commit entries of their own, so this reads the member's only.
  defp entries_of(member_id), do: Repo.all(from e in Entry, where: e.subject_id == ^member_id)
end
