defmodule LoyaltyEngine.Partners.OnboardPartnerTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.SqlConstraints, only: [count: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  setup :verify_on_exit!

  setup do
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

  test "[RM_7_13] creates the partner, its first program, and its first user, and invites them" do
    test = self()

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner ->
      send(test, {:invitation, to, link, partner})
      :ok
    end)

    assert {:ok, %{partner: partner, program: program, user: user}} = Partners.onboard(@attrs)
    assert {partner.name, program.name, program.currency} == {"Acme", "Acme Points", "ACME"}
    assert Identity.roles(user) == [:partner_user]
    assert user.partner_id == partner.public_id

    assert_received {:invitation, "grace.t19@acme.com",
                     "https://app.test/sign-in#token=" <> token, "Acme"}

    assert {:ok, %{user: ^user}} = Identity.sign_in(token)
  end

  test "[RM_7_13] names the program after the partner, and invites nobody without a user" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)

    assert {:ok, %{program: %{name: "Acme"}, user: nil}} =
             Partners.onboard(Map.drop(@attrs, [:program_name, :user_email]))
  end

  test "[RM_7_13] creates the user without inviting them when asked" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)

    assert {:ok, %{user: %{email: "grace.t19@acme.com"}}} =
             Partners.onboard(@attrs, invite: false)
  end

  test "[RM_7_13] creates nothing and invites nobody when a part is rejected" do
    expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)
    {:ok, _user} = Identity.register_user(%{email: "taken.t19@example.com"})

    assert Partners.onboard(%{@attrs | user_email: "taken.t19@example.com"}) ==
             {:error, :email_taken}

    assert Partners.onboard(%{@attrs | currency: "DEMO"}) == {:error, :currency_taken}
    assert Partners.onboard(%{@attrs | name: "Demo partner"}) == {:error, :name_taken}

    assert count("partners.partners") == 1
    assert count("ledger.programs") == 1
  end

  test "[RM_7_13] reports invalid fields by the field of the onboarding" do
    assert {:error, {:invalid, %{name: :required}}} = Partners.onboard(%{@attrs | name: ""})
    assert {:error, {:invalid, %{currency: _code}}} = Partners.onboard(%{@attrs | currency: "x"})

    assert {:error, {:invalid, %{user_email: _code}}} =
             Partners.onboard(%{@attrs | user_email: "nope"})
  end
end
