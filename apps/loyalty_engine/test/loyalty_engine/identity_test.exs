defmodule LoyaltyEngine.IdentityTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  # The address of the client of a request, as the API reads it.
  @client {198, 51, 100, 1}

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.MemberLinkerMock
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.SqlConstraints

  setup :verify_on_exit!

  setup do
    # Each change of a user, a key, or a partner records an audit entry (D57).
    LoyaltyEngine.DataCase.stub_audit_log()
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    stub_with_adapter(ApiKeyStore)
    stub_with_adapter(MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)
    :ok
  end

  # Requests a link for the email and returns the token the email carries.
  defp emailed_token(email) do
    test = self()

    expect(SignInLinkSenderMock, :deliver, fn to, link ->
      send(test, {:link, to, link})
      :ok
    end)

    assert Identity.request_sign_in_link(email) == :ok
    assert_received {:link, _to, "https://app.test/sign-in#token=" <> token}
    token
  end

  test "[BE_7_5] registers a user, and an operator has the operator role" do
    assert {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com", operator: true})
    assert Identity.roles(user) == [:operator]

    assert Identity.register_user(%{email: "ADA.t08@example.com"}) == {:error, :email_taken}

    assert Identity.register_user(%{email: "ada"}) ==
             {:error, {:invalid, %{email: :invalid_format}}}
  end

  test "[BE_7_5] emails a sign-in link to a known user, at their stored email" do
    {:ok, _user} = Identity.register_user(%{email: "ada.t08@example.com"})
    test = self()

    expect(SignInLinkSenderMock, :deliver, fn to, _link ->
      send(test, {:to, to})
      :ok
    end)

    assert Identity.request_sign_in_link(" ADA.t08@example.com ") == :ok
    assert_received {:to, "ada.t08@example.com"}
  end

  test "[BE_7_5] answers the same for an unknown email and sends nothing" do
    expect(SignInLinkSenderMock, :deliver, 0, fn _to, _link -> :ok end)

    assert Identity.request_sign_in_link("nobody.t08@example.com") == :ok
  end

  test "[BE_7_5] answers the same when the email cannot be sent" do
    {:ok, _user} = Identity.register_user(%{email: "ada.t08@example.com"})
    expect(SignInLinkSenderMock, :deliver, fn _to, _link -> {:error, :unavailable} end)

    assert ExUnit.CaptureLog.capture_log(fn ->
             assert Identity.request_sign_in_link("ada.t08@example.com") == :ok
           end) =~ "sign-in link"
  end

  test "[BE_7_5] requires an email to request a link" do
    for email <- [nil, "", "  ", 42] do
      assert Identity.request_sign_in_link(email) == {:error, {:invalid, %{email: :required}}}
    end
  end

  test "[BE_7_5] does not sign in with an unknown token, nor authenticate a link token" do
    {:ok, _user} = Identity.register_user(%{email: "ada.t08@example.com"})
    token = emailed_token("ada.t08@example.com")

    assert Identity.authenticate(:session, token) == {:error, :unauthenticated}
    assert Identity.sign_in("unknown") == {:error, :invalid_link}
    assert Identity.sign_in(nil) == {:error, :invalid_link}
  end

  test "[BE_7_5] a personal token needs a name of at most 100 characters" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    assert Identity.create_personal_token(user, %{}, test_actor()) ==
             {:error, {:invalid, %{name: :required}}}

    assert Identity.create_personal_token(user, %{name: String.duplicate("a", 101)}, test_actor()) ==
             {:error, {:invalid, %{name: :too_long}}}
  end

  test "[BE_7_13] invites a user with a link that signs them in once, for 7 days" do
    test = self()
    {:ok, user} = Identity.register_user(%{email: "grace.t08@acme.com"})

    expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, "Acme" ->
      send(test, {:invitation, to, link})
      :ok
    end)

    assert Identity.invite_user(user, "Acme") == :ok

    assert_received {:invitation, "grace.t08@acme.com",
                     "https://app.test/sign-in#token=" <> token}

    assert {:ok, %{user: ^user}} = Identity.sign_in(token)
    assert Identity.sign_in(token) == {:error, :invalid_link}
  end

  test "[BE_7_13] answers :ok when the invitation cannot be sent" do
    {:ok, user} = Identity.register_user(%{email: "grace.t08@acme.com"})

    expect(SignInLinkSenderMock, :deliver_invitation, fn _to, _link, _partner ->
      {:error, :down}
    end)

    assert ExUnit.CaptureLog.capture_log(fn ->
             assert Identity.invite_user(user, "Acme") == :ok
           end) =~
             "could not send an invitation"
  end

  describe "API keys" do
    setup do
      partner_id = LoyaltyEngine.SqlConstraints.insert_partner!("Identity Keys")
      {:ok, user} = Identity.register_user(%{email: "ada.t08@acme.com", partner_id: partner_id})
      %{user: user, partner_id: partner_id}
    end

    test "[BE_7_8] a partner user creates, lists, uses, and revokes the partner's keys",
         %{user: user, partner_id: partner_id} do
      assert {:ok, %{api_key: api_key, secret: "le_live_" <> _ = secret}} =
               Identity.create_api_key(user, partner_id, %{name: " Shop "}, test_actor())

      assert %{name: "Shop", partner_id: ^partner_id, last_used_at: nil} = api_key

      assert {:ok, %{public_id: public_id, partner_id: ^partner_id} = used} =
               Identity.authenticate_api_key(secret, @client)

      assert public_id == api_key.public_id
      assert %DateTime{} = used.last_used_at

      assert {:ok, [%{public_id: ^public_id, last_used_at: %DateTime{}}]} =
               Identity.list_api_keys(user, partner_id)

      assert {:ok, %{revoked_at: %DateTime{}}} =
               Identity.revoke_api_key(user, partner_id, public_id, test_actor())

      assert Identity.authenticate_api_key(secret, @client) == {:error, :unauthenticated}
      assert {:ok, [%{revoked_at: %DateTime{}}]} = Identity.list_api_keys(user, partner_id)
    end

    test "[BE_7_8] rejects a secret that is not an active key's", %{
      user: user,
      partner_id: partner_id
    } do
      {:ok, %{secret: secret}} =
        Identity.create_api_key(user, partner_id, %{name: "Shop"}, test_actor())

      for invalid <- [secret <> "x", "le_live_unknown_secret", "le_pat_x", nil] do
        assert Identity.authenticate_api_key(invalid, @client) == {:error, :unauthenticated}
      end
    end

    test "[BE_7_8] a key needs a name", %{user: user, partner_id: partner_id} do
      assert Identity.create_api_key(user, partner_id, %{}, test_actor()) ==
               {:error, {:invalid, %{name: :required}}}
    end

    test "[BE_7_17] an operator manages any partner's keys, and a user only their partner's",
         %{user: user, partner_id: partner_id} do
      {:ok, operator} = Identity.register_user(%{email: "op.t08@example.com", operator: true})
      {:ok, nobody} = Identity.register_user(%{email: "nobody.t08@example.com"})

      assert {:ok, %{api_key: api_key}} =
               Identity.create_api_key(operator, partner_id, %{name: "Shop"}, test_actor())

      assert {:ok, [_key]} = Identity.list_api_keys(operator, partner_id)

      other_partner = LoyaltyEngine.SqlConstraints.insert_partner!("Identity Other")

      for {actor, partner} <- [{user, other_partner}, {nobody, partner_id}] do
        assert Identity.create_api_key(actor, partner, %{name: "Shop"}, test_actor()) ==
                 {:error, :not_allowed}

        assert Identity.list_api_keys(actor, partner) == {:error, :not_allowed}

        assert Identity.revoke_api_key(actor, partner, api_key.public_id, test_actor()) ==
                 {:error, :not_allowed}
      end

      {:ok, %{api_key: other_key}} =
        Identity.create_api_key(operator, other_partner, %{name: "Shop"}, test_actor())

      assert Identity.revoke_api_key(user, partner_id, other_key.public_id, test_actor()) ==
               {:error, :not_found}

      assert Identity.revoke_api_key(user, partner_id, "42", test_actor()) == {:error, :not_found}
    end

    test "[BE_7_17] records who created and who revoked a key",
         %{user: user, partner_id: partner_id} do
      {:ok, operator} = Identity.register_user(%{email: "op.t08@example.com", operator: true})

      {:ok, %{api_key: api_key}} =
        Identity.create_api_key(operator, partner_id, %{name: "Shop"}, test_actor())

      assert {api_key.created_by_user_id, api_key.revoked_by_user_id} == {operator.public_id, nil}

      {:ok, revoked} = Identity.revoke_api_key(user, partner_id, api_key.public_id, test_actor())

      assert {revoked.created_by_user_id, revoked.revoked_by_user_id} ==
               {operator.public_id, user.public_id}
    end

    test "[BE_11_3] a key with address ranges authenticates only from an address in them",
         %{user: user, partner_id: partner_id} do
      {:ok, %{api_key: api_key, secret: secret}} =
        Identity.create_api_key(
          user,
          partner_id,
          %{name: "Shop", allowed_ips: ["203.0.113.0/24"]},
          test_actor()
        )

      assert api_key.allowed_ips == ["203.0.113.0/24"]
      assert {:ok, _api_key} = Identity.authenticate_api_key(secret, {203, 0, 113, 7})

      for address <- [@client, nil] do
        assert Identity.authenticate_api_key(secret, address) == {:error, :address_not_allowed}
      end

      assert {:ok, [%{last_used_at: %DateTime{}}]} = Identity.list_api_keys(user, partner_id)
    end

    test "[BE_11_3] the users who manage a partner's keys replace the address ranges of an active one",
         %{user: user, partner_id: partner_id} do
      {:ok, %{api_key: api_key, secret: secret}} =
        Identity.create_api_key(user, partner_id, %{name: "Shop"}, test_actor())

      assert {:ok, %{allowed_ips: ["203.0.113.7/32"]}} =
               Identity.set_api_key_allowed_ips(
                 user,
                 partner_id,
                 api_key.public_id,
                 %{
                   allowed_ips: ["203.0.113.7"]
                 },
                 test_actor()
               )

      assert Identity.authenticate_api_key(secret, @client) == {:error, :address_not_allowed}

      assert Identity.set_api_key_allowed_ips(
               user,
               partner_id,
               api_key.public_id,
               %{
                 allowed_ips: ["x"]
               },
               test_actor()
             ) == {:error, {:invalid, %{allowed_ips: :invalid_format}}}

      {:ok, nobody} = Identity.register_user(%{email: "nobody.t08@example.com"})

      assert Identity.set_api_key_allowed_ips(
               nobody,
               partner_id,
               api_key.public_id,
               %{
                 allowed_ips: []
               },
               test_actor()
             ) == {:error, :not_allowed}

      assert Identity.set_api_key_allowed_ips(
               user,
               partner_id,
               "42",
               %{allowed_ips: []},
               test_actor()
             ) ==
               {:error, :not_found}

      {:ok, _revoked} = Identity.revoke_api_key(user, partner_id, api_key.public_id, test_actor())

      assert Identity.set_api_key_allowed_ips(
               user,
               partner_id,
               api_key.public_id,
               %{
                 allowed_ips: []
               },
               test_actor()
             ) == {:error, :revoked}
    end
  end

  test "[BE_7_24] lists a partner's users for its users and operators only" do
    partner = LoyaltyEngine.SqlConstraints.insert_partner!("Users Inc")
    other = LoyaltyEngine.SqlConstraints.insert_partner!("Others Inc")
    {:ok, ada} = Identity.register_user(%{email: "ada.t08@users.example", partner_id: partner})
    {:ok, lin} = Identity.register_user(%{email: "lin.t08@users.example", partner_id: partner})
    {:ok, kim} = Identity.register_user(%{email: "kim.t08@others.example", partner_id: other})
    {:ok, operator} = Identity.register_user(%{email: "op.t08@example.com", operator: true})
    {:ok, nobody} = Identity.register_user(%{email: "nobody.t08@example.com"})

    for viewer <- [ada, operator] do
      assert Identity.list_partner_users(viewer, partner) == {:ok, [ada, lin]}
    end

    for viewer <- [kim, nobody] do
      assert Identity.list_partner_users(viewer, partner) == {:error, :not_allowed}
    end
  end

  test "[BE_8_20] signs in once with the emailed token, recording when, and authenticates the session" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})
    token = emailed_token("ada.t08@example.com")

    assert {:ok, %{user: ^user, session_token: session}} = Identity.sign_in(token)
    assert Identity.sign_in(token) == {:error, :invalid_link}
    assert {:ok, signed_in} = Identity.authenticate(:session, session)
    assert {signed_in.public_id, user.last_signed_in_at} == {user.public_id, nil}
    assert %DateTime{} = signed_in.last_signed_in_at

    assert Identity.sign_out(session) == :ok
    assert Identity.authenticate(:session, session) == {:error, :unauthenticated}
  end

  describe "operators" do
    setup do
      {:ok, operator} = Identity.register_user(%{email: "op.t08@example.com", operator: true})
      %{operator: operator}
    end

    defp expect_operator_invitation do
      test = self()

      expect(SignInLinkSenderMock, :deliver_operator_invitation, fn to, link ->
        send(test, {:invitation, to, link})
        :ok
      end)
    end

    defp invited_token(email) do
      assert_received {:invitation, ^email, "https://app.test/sign-in#token=" <> token}
      token
    end

    test "[BE_8_20] an operator invites an operator, who is listed as invited until signing in",
         %{operator: operator} do
      expect_operator_invitation()

      assert {:ok, grace} =
               Identity.invite_operator(
                 operator,
                 %{email: " grace.t08@example.com "},
                 test_actor()
               )

      assert {grace.email, Identity.roles(grace), grace.last_signed_in_at} ==
               {"grace.t08@example.com", [:operator], nil}

      assert {:ok, [^operator, ^grace]} = Identity.list_operators(operator)

      assert {:ok, %{user: _grace}} = Identity.sign_in(invited_token("grace.t08@example.com"))

      assert {:ok, [_operator, %{last_signed_in_at: %DateTime{}}]} =
               Identity.list_operators(operator)
    end

    test "[BE_8_20] rejects an invalid email, a partner user's or an operator's, and a non-operator",
         %{operator: operator} do
      partner = LoyaltyEngine.SqlConstraints.insert_partner!("Operators Inc")
      {:ok, ada} = Identity.register_user(%{email: "ada.t08@ops.example", partner_id: partner})

      assert Identity.invite_operator(operator, %{email: "nope"}, test_actor()) ==
               {:error, {:invalid, %{email: :invalid_format}}}

      assert Identity.invite_operator(operator, %{email: "ADA.t08@ops.example"}, test_actor()) ==
               {:error, :email_taken}

      assert Identity.invite_operator(operator, %{email: "op.t08@example.com"}, test_actor()) ==
               {:error, :email_taken}

      assert Identity.invite_operator(ada, %{email: "kim.t08@example.com"}, test_actor()) ==
               {:error, :not_allowed}

      assert Identity.list_operators(ada) == {:error, :not_allowed}

      assert Identity.revoke_operator(ada, operator.public_id, test_actor()) ==
               {:error, :not_allowed}
    end

    test "[BE_8_20] revokes another operator, ending their sessions and tokens, never oneself",
         %{operator: operator} do
      {:ok, grace} = Identity.register_user(%{email: "grace.t08@example.com", operator: true})

      {:ok, %{secret: personal}} =
        Identity.create_personal_token(grace, %{name: "cli"}, test_actor())

      {:ok, %{session_token: session}} = Identity.sign_in(emailed_token("grace.t08@example.com"))

      assert Identity.revoke_operator(operator, operator.public_id, test_actor()) ==
               {:error, :self}

      assert {:ok, revoked} = Identity.revoke_operator(operator, grace.public_id, test_actor())
      assert Identity.roles(revoked) == []

      assert Identity.authenticate(:session, session) == {:error, :unauthenticated}
      assert Identity.authenticate(:personal, personal) == {:error, :unauthenticated}
      assert Identity.list_operators(operator) == {:ok, [operator]}

      assert Identity.revoke_operator(operator, grace.public_id, test_actor()) ==
               {:error, :not_found}

      assert Identity.revoke_operator(operator, Ecto.UUID.generate(), test_actor()) ==
               {:error, :not_found}

      assert Identity.revoke_operator(operator, "nope", test_actor()) == {:error, :not_found}
    end

    test "[BE_8_20] a revoked operator cannot revoke anyone, so one operator always remains",
         %{operator: operator} do
      {:ok, grace} = Identity.register_user(%{email: "grace.t08@example.com", operator: true})

      assert {:ok, _revoked} = Identity.revoke_operator(operator, grace.public_id, test_actor())

      assert Identity.revoke_operator(grace, operator.public_id, test_actor()) ==
               {:error, :not_allowed}

      assert Identity.list_operators(operator) == {:ok, [operator]}
    end

    test "[BE_8_20] invites a revoked operator again, who is an operator again",
         %{operator: operator} do
      {:ok, grace} = Identity.register_user(%{email: "grace.t08@example.com", operator: true})
      {:ok, _revoked} = Identity.revoke_operator(operator, grace.public_id, test_actor())
      expect_operator_invitation()

      assert {:ok, again} =
               Identity.invite_operator(operator, %{email: "Grace.t08@example.com"}, test_actor())

      assert {again.public_id, Identity.roles(again)} == {grace.public_id, [:operator]}
      assert {:ok, %{user: _grace}} = Identity.sign_in(invited_token("grace.t08@example.com"))
    end
  end

  test "[BE_9_3] sends a link to a member without a user, whose sign-in creates their member user" do
    member_id = SqlConstraints.insert_member!("ana.t08@example.com")
    token = emailed_token(" ANA.t08@example.com ")

    assert {:ok, %{user: user}} = Identity.sign_in(token)
    assert user.email == "ana.t08@example.com"
    assert Identity.roles(user) == [:member]
    assert Identity.member_ids(user) == [member_id]
  end

  test "[BE_9_3] links a member to the user with their email, who gains the member role" do
    member_id = SqlConstraints.insert_member!("ada.t08@example.com")
    {:ok, user} = Identity.register_user(%{email: "ADA.t08@example.com", operator: true})
    assert Identity.roles(user) == [:operator]

    assert {:ok, %{user: signed_in, session_token: session}} =
             Identity.sign_in(emailed_token("ada.t08@example.com"))

    assert Identity.roles(signed_in) == [:operator, :member]
    assert {:ok, authenticated} = Identity.authenticate(:session, session)
    assert Identity.member_ids(authenticated) == [member_id]

    {:ok, %{user: again}} = Identity.sign_in(emailed_token("ada.t08@example.com"))
    assert Identity.member_ids(again) == [member_id]
  end

  test "[BE_9_3] a user without a member signs in without the member role" do
    {:ok, _user} = Identity.register_user(%{email: "ada.t08@example.com"})

    assert {:ok, %{user: user}} = Identity.sign_in(emailed_token("ada.t08@example.com"))
    assert {Identity.roles(user), Identity.member_ids(user)} == {[], []}
  end

  # Adds the email for the user and returns the token its verification link carries.
  defp verification_token(user, email) do
    test = self()

    expect(SignInLinkSenderMock, :deliver_email_verification, fn to, link ->
      send(test, {:verification, to, link})
      :ok
    end)

    assert Identity.add_email(user, email) == :ok
    assert_received {:verification, _to, "https://app.test/verify-email#token=" <> token}
    token
  end

  test "[BE_9_4] verifying another email links the user to its member, once" do
    ada_id = SqlConstraints.insert_member!("ada.t08@example.com")
    work_id = SqlConstraints.insert_member!("ada.t08@work.example")
    {:ok, %{user: user}} = Identity.sign_in(emailed_token("ada.t08@example.com"))

    token = verification_token(user, " ada.t08@work.example ")

    assert {:ok, verified} = Identity.verify_email(token)
    assert Identity.member_ids(verified) == [ada_id, work_id]
    assert Identity.verify_email(token) == {:error, :invalid_link}
    assert Identity.verify_email(nil) == {:error, :invalid_link}
  end

  test "[BE_9_4] a member linked to another user is linked to both" do
    work_id = SqlConstraints.insert_member!("ada.t08@work.example")
    {:ok, %{user: work_user}} = Identity.sign_in(emailed_token("ada.t08@work.example"))
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    {:ok, verified} = Identity.verify_email(verification_token(user, "ada.t08@work.example"))

    assert Identity.member_ids(verified) == [work_id]
    {:ok, %{user: work_again}} = Identity.sign_in(emailed_token("ada.t08@work.example"))
    assert Identity.member_ids(work_again) == [work_id]
    assert work_again.id == work_user.id
  end

  test "[BE_9_4] verifying an email without a member links nothing" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    {:ok, verified} = Identity.verify_email(verification_token(user, "nobody.t08@example.com"))

    assert Identity.member_ids(verified) == []
  end

  test "[BE_9_4] requires a valid email, and answers the same when it cannot be sent" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    assert Identity.add_email(user, " ") == {:error, {:invalid, %{email: :required}}}
    assert Identity.add_email(user, nil) == {:error, {:invalid, %{email: :required}}}
    assert Identity.add_email(user, "ada") == {:error, {:invalid, %{email: :invalid_format}}}

    expect(SignInLinkSenderMock, :deliver_email_verification, fn _to, _link ->
      {:error, :unavailable}
    end)

    assert ExUnit.CaptureLog.capture_log(fn ->
             assert Identity.add_email(user, "ada.t08@work.example") == :ok
           end) =~ "email verification"
  end

  test "[BE_9_5] a repeat sign-in neither inserts nor reloads the member link" do
    member_id = SqlConstraints.insert_member!("ada.t08@example.com")
    {:ok, %{user: user}} = Identity.sign_in(emailed_token("ada.t08@example.com"))
    assert Identity.member_ids(user) == [member_id]

    stub(MemberLinkerMock, :link_member, fn _user, _member_id -> flunk("linked again") end)

    assert {:ok, %{user: again}} = Identity.sign_in(emailed_token("ada.t08@example.com"))
    assert Identity.member_ids(again) == [member_id]
  end

  test "[BE_9_7] verifies an email of more than 255 characters" do
    email = String.duplicate("a", 300) <> "@example.com"
    member_id = SqlConstraints.insert_member!(email)
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    assert {:ok, verified} = Identity.verify_email(verification_token(user, email))
    assert Identity.member_ids(verified) == [member_id]
  end

  test "[BE_9_7] adding an email deletes the expired verifications, and only those" do
    {:ok, ada} = Identity.register_user(%{email: "ada.t08@example.com"})
    {:ok, grace} = Identity.register_user(%{email: "grace.t08@example.com"})
    _expired = verification_token(ada, "expired.t08@example.com")
    :ok = TokenStore.insert_invitation(ada, :crypto.strong_rand_bytes(32))

    Repo.query!("UPDATE identity.users_tokens SET inserted_at = now() - interval '901 seconds'")

    valid = verification_token(ada, "valid.t08@example.com")
    _new = verification_token(grace, "new.t08@example.com")

    assert %{rows: [["new.t08@example.com"], ["valid.t08@example.com"], [nil]]} =
             Repo.query!("SELECT email FROM identity.users_tokens ORDER BY email")

    assert {:ok, _verified} = Identity.verify_email(valid)
  end

  test "[BE_11_4] a personal token expires after 24 hours, or the days asked, at most 30" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})
    before = DateTime.utc_now()

    assert {:ok, %{token: day}} =
             Identity.create_personal_token(user, %{name: "CLI"}, test_actor())

    assert {:ok, %{token: unset}} =
             Identity.create_personal_token(
               user,
               %{name: "CLI", expires_in_days: nil},
               test_actor()
             )

    assert {:ok, %{token: month}} =
             Identity.create_personal_token(
               user,
               %{name: "CI", expires_in_days: 30},
               test_actor()
             )

    assert DateTime.diff(day.expires_at, before, :hour) == 24
    assert DateTime.diff(unset.expires_at, before, :hour) == 24
    assert DateTime.diff(month.expires_at, before, :day) == 30

    for days <- [0, 31, -1, 1.5, "7", "many"] do
      assert Identity.create_personal_token(
               user,
               %{name: "CLI", expires_in_days: days},
               test_actor()
             ) ==
               {:error, {:invalid, %{expires_in_days: :out_of_range}}}
    end
  end

  test "[BE_11_4] an expired personal token never authenticates" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    {:ok, %{token: token, secret: secret}} =
      Identity.create_personal_token(user, %{name: "CLI"}, test_actor())

    Repo.query!(
      "UPDATE identity.users_tokens SET expires_at = now() - interval '1 second' WHERE public_id = $1",
      [Ecto.UUID.dump!(token.public_id)]
    )

    assert Identity.authenticate(:personal, secret) == {:error, :unauthenticated}
    assert [%{public_id: public_id}] = Identity.list_personal_tokens(user)
    assert public_id == token.public_id
  end

  test "[BE_11_29] creates, lists, authenticates, and revokes personal tokens, returning the revoked one" do
    {:ok, user} = Identity.register_user(%{email: "ada.t08@example.com"})

    assert {:ok, %{token: token, secret: "le_pat_" <> _ = secret}} =
             Identity.create_personal_token(user, %{name: " CLI "}, test_actor())

    assert token.name == "CLI"
    assert Identity.authenticate(:personal, secret) == {:ok, user}
    assert Identity.authenticate(:session, secret) == {:error, :unauthenticated}
    assert Identity.list_personal_tokens(user) == [token]

    assert Identity.revoke_personal_token(user, token.public_id, test_actor()) == {:ok, token}
    assert Identity.authenticate(:personal, secret) == {:error, :unauthenticated}

    assert Identity.revoke_personal_token(user, token.public_id, test_actor()) ==
             {:error, :not_found}

    assert Identity.revoke_personal_token(user, "42", test_actor()) == {:error, :not_found}
  end

  describe "the audit log" do
    setup do
      partner_id = LoyaltyEngine.SqlConstraints.insert_partner!("Identity Audit")
      {:ok, user} = Identity.register_user(%{email: "ada.t29@acme.com", partner_id: partner_id})
      {:ok, operator} = Identity.register_user(%{email: "op.t29@example.com", operator: true})
      test = self()

      stub(EntryRecorderMock, :insert_entry, fn entry ->
        send(test, {:entry, entry})
        :ok
      end)

      %{user: user, partner_id: partner_id, operator: operator}
    end

    # The entries recorded so far, oldest first, without the actor.
    defp recorded do
      receive do
        {:entry, %Entry{} = entry} ->
          [
            Map.take(entry, [:action, :partner_id, :subject_type, :subject_id, :details])
            | recorded()
          ]
      after
        0 -> []
      end
    end

    test "[BE_11_29] records a personal token's creation and revocation as the actor, with its name",
         %{user: user, partner_id: partner_id} do
      actor = {:user, user.public_id, user.email}
      {:ok, %{token: token}} = Identity.create_personal_token(user, %{name: "CLI"}, actor)
      {:ok, _token} = Identity.revoke_personal_token(user, token.public_id, actor)
      id = token.public_id

      assert recorded() == [
               %{
                 action: :personal_token_created,
                 partner_id: partner_id,
                 subject_type: :personal_token,
                 subject_id: id,
                 details: %{name: "CLI"}
               },
               %{
                 action: :personal_token_revoked,
                 partner_id: partner_id,
                 subject_type: :personal_token,
                 subject_id: id,
                 details: %{name: "CLI"}
               }
             ]
    end

    test "[BE_11_29] records each change of an API key for its partner, with its name and ranges",
         %{user: user, partner_id: partner_id} do
      attrs = %{name: "Shop", allowed_ips: ["203.0.113.0/24"]}
      {:ok, %{api_key: key}} = Identity.create_api_key(user, partner_id, attrs, test_actor())

      {:ok, %{api_key: open}} =
        Identity.create_api_key(user, partner_id, %{name: "Open"}, test_actor())

      {:ok, _key} =
        Identity.set_api_key_allowed_ips(
          user,
          partner_id,
          key.public_id,
          %{allowed_ips: []},
          test_actor()
        )

      {:ok, _key} = Identity.revoke_api_key(user, partner_id, key.public_id, test_actor())
      {:ok, _key} = Identity.archive_api_key(user, partner_id, key.public_id, test_actor())

      assert Enum.map(recorded(), &{&1.action, &1.partner_id, &1.subject_id, &1.details}) == [
               {:api_key_created, partner_id, key.public_id,
                %{name: "Shop", allowed_ips: ["203.0.113.0/24"]}},
               {:api_key_created, partner_id, open.public_id, %{name: "Open"}},
               {:api_key_allowed_ips_set, partner_id, key.public_id,
                %{name: "Shop", allowed_ips: []}},
               {:api_key_revoked, partner_id, key.public_id, %{name: "Shop"}},
               {:api_key_archived, partner_id, key.public_id, %{name: "Shop"}}
             ]
    end

    test "[BE_11_29] records each invitation and revocation of an operator, for no partner",
         %{operator: operator} do
      stub(SignInLinkSenderMock, :deliver_operator_invitation, fn _to, _link -> :ok end)

      {:ok, grace} =
        Identity.invite_operator(operator, %{email: "grace.t29@example.com"}, test_actor())

      {:ok, _grace} = Identity.revoke_operator(operator, grace.public_id, test_actor())

      {:ok, _grace} =
        Identity.invite_operator(operator, %{email: "grace.t29@example.com"}, test_actor())

      details = %{user_id: grace.public_id, email: "grace.t29@example.com"}

      assert [
               %{
                 action: :operator_invited,
                 partner_id: nil,
                 subject_type: :user,
                 details: ^details
               },
               %{
                 action: :operator_revoked,
                 partner_id: nil,
                 subject_type: :user,
                 details: ^details
               },
               %{
                 action: :operator_invited,
                 partner_id: nil,
                 subject_type: :user,
                 details: ^details
               }
             ] = recorded()
    end

    test "[BE_11_29] records no rejected change, and makes none whose entry fails",
         %{user: user, partner_id: partner_id, operator: operator} do
      assert {:error, {:invalid, _errors}} =
               Identity.create_personal_token(user, %{}, test_actor())

      assert {:error, :not_allowed} =
               Identity.create_api_key(user, Ecto.UUID.generate(), %{name: "Shop"}, test_actor())

      assert {:error, :not_found} =
               Identity.revoke_api_key(user, partner_id, Ecto.UUID.generate(), test_actor())

      assert {:error, :self} =
               Identity.revoke_operator(operator, operator.public_id, test_actor())

      assert recorded() == []

      expect(EntryRecorderMock, :insert_entry, fn _entry -> raise "the log is unavailable" end)

      assert_raise RuntimeError, "the log is unavailable", fn ->
        Identity.create_api_key(user, partner_id, %{name: "Shop"}, test_actor())
      end

      assert Identity.list_api_keys(user, partner_id) == {:ok, []}
    end
  end
end
