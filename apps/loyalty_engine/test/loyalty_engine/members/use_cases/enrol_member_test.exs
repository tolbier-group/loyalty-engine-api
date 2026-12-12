defmodule LoyaltyEngine.Members.UseCases.EnrolMemberTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints
  import Mox
  import Swoosh.TestAssertions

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

  setup do
    stub_with_adapter(MemberStore)
    stub_with_adapter(PartnerStore)
    stub_with_adapter(EnrolmentMailer)
    :ok
  end

  defp ada(reference, email \\ "lin.t16@example.com"),
    do: %{customer_reference: reference, name: "Ada Lovelace", email: email}

  test "[RM_7_7] leaves no member or enrolment when the wallet cannot be opened" do
    expect(WalletOpenerMock, :open, fn _member_id -> {:error, :wallet_exists} end)

    assert Members.enrol(Partners.demo_partner_id(), ada("C-1")) == {:error, :wallet_exists}

    assert count("members.members") == 0
    assert count("members.enrolments") == 0
    refute_email_sent()
  end

  test "[RM_7_7] a new member, their wallet, and the enrolment can be read back from both contexts" do
    stub_with_adapter(WalletStore)
    partner = Partners.demo_partner_id()

    assert {:ok, enrolment} = Members.enrol(partner, ada("C-1"))

    assert Members.fetch_member(partner, enrolment.member.public_id) == {:ok, enrolment}
    assert {:ok, %{entries: [^enrolment], total: 1}} = Members.list_members(partner, %{})

    assert {:ok, %{entries: [wallet], total: 1}} =
             Ledger.list_wallets(partner, enrolment.member.public_id, %{})

    assert wallet.accounts == []
  end

  test "[RM_7_7] emails the customer a notice naming the partner" do
    stub_with_adapter(WalletStore)
    acme = insert_partner!("Acme Enrolments")

    {:ok, _enrolment} = Members.enrol(acme, ada("A-9"))

    assert_email_sent(fn sent ->
      assert sent.to == [{"Ada Lovelace", "lin.t16@example.com"}]
      assert sent.subject == "Acme Enrolments enrolled you in its loyalty program"
      assert sent.text_body =~ "customer reference A-9"
    end)
  end

  test "[RM_7_7] rejects a NUL character and stores nothing" do
    assert Members.enrol(Partners.demo_partner_id(), %{ada("C-1") | name: "Ada\0"}) ==
             {:error, {:invalid, %{name: :invalid_format}}}

    assert count("members.members") == 0
  end

  test "[RM_7_21] inside a larger transaction, emails the notice only after it commits" do
    stub_with_adapter(WalletStore)
    partner = Partners.demo_partner_id()

    assert Transaction.run(fn ->
             {:ok, _enrolment} = Members.enrol(partner, ada("C-1"))
             refute_email_sent()
             {:error, :rolled_back}
           end) == {:error, :rolled_back}

    assert count("members.members") == 0
    refute_email_sent()

    assert {:ok, _enrolment} =
             Transaction.run(fn ->
               Members.enrol(partner, ada("C-2", "grace.t16@example.com"))
             end)

    assert_email_sent(to: {"Ada Lovelace", "grace.t16@example.com"})
  end

  test "[RM_11_1] two partners enrolling one person reach one member and its email, each seeing its part" do
    stub_with_adapter(WalletStore)
    demo = Partners.demo_partner_id()
    acme = insert_partner!("Acme Enrolments")

    {:ok, by_demo} = Members.enrol(demo, ada("C-1"))

    {:ok, by_acme} =
      Members.enrol(acme, %{ada("A-9", "LIN.t16@example.com") | name: "A. Lovelace"})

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
end
