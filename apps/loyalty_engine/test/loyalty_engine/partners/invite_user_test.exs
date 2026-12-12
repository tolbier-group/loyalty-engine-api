defmodule LoyaltyEngine.Partners.InviteUserTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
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
          Partners.Adapters.Ecto.PartnerStore
        ],
        do: stub_with_adapter(store)

    {:ok, partner} = Partners.register(%{name: "Acme"})

    {:ok, ada} =
      Identity.register_user(%{email: "ada.t18@acme.com", partner_id: partner.public_id})

    %{partner: partner, ada: ada}
  end

  test "[RM_7_14] registers a colleague as a user of the partner, and invites them", %{
    partner: partner,
    ada: ada
  } do
    test = self()

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner_name ->
      send(test, {:invitation, to, link, partner_name})
      :ok
    end)

    assert {:ok, user} =
             Partners.invite_user(ada, partner.public_id, %{email: "lin.t18@acme.com"})

    assert Identity.roles(user) == [:partner_user]
    assert user.partner_id == partner.public_id

    assert_received {:invitation, "lin.t18@acme.com", "https://app.test/sign-in#token=" <> token,
                     "Acme"}

    assert {:ok, %{user: ^user}} = Identity.sign_in(token)
  end

  test "[RM_7_14] invites nobody when the email is invalid or taken, or the partner unknown", %{
    partner: partner,
    ada: ada
  } do
    {:ok, operator} = Identity.register_user(%{email: "op.t18@example.com", operator: true})

    expect(SignInLinkSenderMock, :deliver_invitation, fn _to, _link, _name -> :ok end)

    assert {:ok, _user} =
             Partners.invite_user(ada, partner.public_id, %{email: "lin.t18@acme.com"})

    assert {:error, {:invalid, %{email: _}}} =
             Partners.invite_user(ada, partner.public_id, %{email: "nope"})

    assert {:error, :email_taken} =
             Partners.invite_user(ada, partner.public_id, %{email: "lin.t18@acme.com"})

    assert {:error, :partner_not_found} =
             Partners.invite_user(operator, Ecto.UUID.generate(), %{email: "kim.t18@acme.com"})
  end

  test "[RM_7_14] lets only the partner's users and operators invite to it", %{partner: partner} do
    {:ok, globex} = Partners.register(%{name: "Globex"})

    {:ok, hank} =
      Identity.register_user(%{email: "hank.t18@globex.com", partner_id: globex.public_id})

    {:ok, nobody} = Identity.register_user(%{email: "nobody.t18@example.com"})

    for inviter <- [hank, nobody] do
      assert {:error, :not_allowed} =
               Partners.invite_user(inviter, partner.public_id, %{email: "lin.t18@acme.com"})
    end
  end
end
