defmodule LoyaltyEngine.Partners.OnboardPartnerTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]
  import LoyaltyEngine.SqlConstraints, only: [count: 1]

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  setup :verify_on_exit!

  setup do
    # Each change of a user, a key, or a partner records an audit entry (D57).
    LoyaltyEngine.DataCase.stub_audit_log()
    # A registered partner gets its webhook endpoint (step 8.7).
    LoyaltyEngine.DataCase.stub_webhooks()

    for store <- [
          Identity.Adapters.Ecto.UserStore,
          Identity.Adapters.Ecto.TokenStore,
          LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
          LoyaltyEngine.Bridges.MemberIdentities,
          Partners.Adapters.Ecto.PartnerStore,
          Ledger.Adapters.Ecto.ProgramStore
        ],
        do: stub_with_adapter(store)

    :ok
  end

  @attrs %{
    name: "Acme",
    program_name: "Acme Points",
    currency: "ACME",
    user_email: "grace.t19@acme.com"
  }

  test "[BE_7_13] creates the partner, its first program, and its first user, and invites them" do
    test = self()

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner ->
      send(test, {:invitation, to, link, partner})
      :ok
    end)

    assert {:ok, %{partner: partner, program: program, user: user}} =
             Partners.onboard(@attrs, test_actor())

    assert {partner.name, program.name, program.currency} == {"Acme", "Acme Points", "ACME"}
    assert Identity.roles(user) == [:partner_user]
    assert user.partner_id == partner.public_id

    assert_received {:invitation, "grace.t19@acme.com",
                     "https://app.test/sign-in#token=" <> token, "Acme"}

    assert {:ok, %{user: ^user}} = Identity.sign_in(token)
  end

  test "[BE_7_13] names the program after the partner, and invites nobody without a user" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)

    assert {:ok, %{program: %{name: "Acme"}, user: nil}} =
             Partners.onboard(Map.drop(@attrs, [:program_name, :user_email]), test_actor())
  end

  test "[BE_7_13] creates the user without inviting them when asked" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)

    assert {:ok, %{user: %{email: "grace.t19@acme.com"}}} =
             Partners.onboard(@attrs, test_actor(), invite: false)
  end

  test "[BE_7_13] creates nothing and invites nobody when a part is rejected" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)
    {:ok, _user} = Identity.register_user(%{email: "taken.t19@example.com"})

    assert Partners.onboard(%{@attrs | user_email: "taken.t19@example.com"}, test_actor()) ==
             {:error, :email_taken}

    assert Partners.onboard(%{@attrs | currency: "DEMO"}, test_actor()) ==
             {:error, :currency_taken}

    assert Partners.onboard(%{@attrs | name: "Demo partner"}, test_actor()) ==
             {:error, :name_taken}

    assert count("partners.partners") == 1
    assert count("ledger.programs") == 1
  end

  test "[BE_7_13] reports invalid fields by the field of the onboarding" do
    assert {:error, {:invalid, %{name: :required}}} =
             Partners.onboard(%{@attrs | name: ""}, test_actor())

    assert {:error, {:invalid, %{currency: _code}}} =
             Partners.onboard(%{@attrs | currency: "x"}, test_actor())

    assert {:error, {:invalid, %{user_email: _code}}} =
             Partners.onboard(%{@attrs | user_email: "nope"}, test_actor())
  end

  # Sends each audit entry to the test instead of storing it.
  defp send_entries do
    test = self()

    stub(EntryRecorderMock, :insert_entry, fn entry ->
      send(test, {:entry, entry})
      :ok
    end)
  end

  test "[BE_11_29] records the actor's onboarding for the new partner, with its program" do
    send_entries()
    actor = {:user, Ecto.UUID.generate(), "op.t29@example.com"}

    assert {:ok, %{partner: partner}} = Partners.onboard(@attrs, actor, invite: false)

    assert_received {:entry, %Entry{} = entry}
    id = partner.public_id

    assert %Entry{
             action: :partner_onboarded,
             actor_type: :user,
             actor_label: "op.t29@example.com",
             partner_id: ^id,
             subject_type: :partner,
             subject_id: ^id,
             details: %{partner: "Acme", program: "Acme Points", currency: "ACME"}
           } = entry
  end

  test "[BE_11_29] records no rejected onboarding" do
    send_entries()
    {:ok, _onboarded} = Partners.onboard(@attrs, test_actor(), invite: false)
    assert_received {:entry, %Entry{action: :partner_onboarded}}

    assert {:error, :name_taken} = Partners.onboard(@attrs, test_actor(), invite: false)
    refute_received {:entry, _entry}
  end
end
