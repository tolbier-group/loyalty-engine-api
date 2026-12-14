defmodule LoyaltyEngine.Partners.InviteUserTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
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
          Partners.Adapters.Ecto.PartnerStore
        ],
        do: stub_with_adapter(store)

    {:ok, partner} = Partners.register(%{name: "Acme"})

    {:ok, ada} =
      Identity.register_user(%{email: "ada.t18@acme.com", partner_id: partner.public_id})

    %{partner: partner, ada: ada}
  end

  test "[BE_7_14] registers a colleague as a user of the partner, and invites them", %{
    partner: partner,
    ada: ada
  } do
    test = self()

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner_name ->
      send(test, {:invitation, to, link, partner_name})
      :ok
    end)

    assert {:ok, user} =
             Partners.invite_user(
               ada,
               partner.public_id,
               %{email: "lin.t18@acme.com"},
               test_actor()
             )

    assert Identity.roles(user) == [:partner_user]
    assert user.partner_id == partner.public_id

    assert_received {:invitation, "lin.t18@acme.com", "https://app.test/sign-in#token=" <> token,
                     "Acme"}

    assert {:ok, %{user: ^user}} = Identity.sign_in(token)
  end

  test "[BE_7_14] invites nobody when the email is invalid or taken, or the partner unknown", %{
    partner: partner,
    ada: ada
  } do
    {:ok, operator} = Identity.register_user(%{email: "op.t18@example.com", operator: true})

    expect(SignInLinkSenderMock, :deliver_invitation, fn _to, _link, _name -> :ok end)

    assert {:ok, _user} =
             Partners.invite_user(
               ada,
               partner.public_id,
               %{email: "lin.t18@acme.com"},
               test_actor()
             )

    assert {:error, {:invalid, %{email: _}}} =
             Partners.invite_user(ada, partner.public_id, %{email: "nope"}, test_actor())

    assert {:error, :email_taken} =
             Partners.invite_user(
               ada,
               partner.public_id,
               %{email: "lin.t18@acme.com"},
               test_actor()
             )

    assert {:error, :partner_not_found} =
             Partners.invite_user(
               operator,
               Ecto.UUID.generate(),
               %{email: "kim.t18@acme.com"},
               test_actor()
             )
  end

  test "[BE_7_14] lets only the partner's users and operators invite to it", %{partner: partner} do
    {:ok, globex} = Partners.register(%{name: "Globex"})

    {:ok, hank} =
      Identity.register_user(%{email: "hank.t18@globex.com", partner_id: globex.public_id})

    {:ok, nobody} = Identity.register_user(%{email: "nobody.t18@example.com"})

    for inviter <- [hank, nobody] do
      assert {:error, :not_allowed} =
               Partners.invite_user(
                 inviter,
                 partner.public_id,
                 %{email: "lin.t18@acme.com"},
                 test_actor()
               )
    end
  end

  # Sends each audit entry to the test instead of storing it.
  defp send_entries do
    test = self()

    stub(EntryRecorderMock, :insert_entry, fn entry ->
      send(test, {:entry, entry})
      :ok
    end)
  end

  test "[BE_11_29] records the actor's invitation for the partner, with the user's email, and no rejected one",
       %{partner: partner, ada: ada} do
    send_entries()
    stub(SignInLinkSenderMock, :deliver_invitation, fn _to, _link, _name -> :ok end)
    actor = {:user, ada.public_id, ada.email}

    assert {:ok, user} =
             Partners.invite_user(ada, partner.public_id, %{email: "lin.t29@acme.com"}, actor)

    assert_received {:entry, %Entry{} = entry}
    {id, partner_id} = {user.public_id, partner.public_id}

    assert %Entry{
             action: :user_invited,
             actor_id: actor_id,
             partner_id: ^partner_id,
             subject_type: :user,
             subject_id: ^id,
             details: %{email: "lin.t29@acme.com"}
           } = entry

    assert actor_id == ada.public_id

    assert {:error, :email_taken} =
             Partners.invite_user(ada, partner.public_id, %{email: "lin.t29@acme.com"}, actor)

    refute_received {:entry, _entry}
  end
end
