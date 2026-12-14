defmodule LoyaltyEngine.ConfiguredSettingsTest do
  # The domain reads the settings that config/runtime.exs takes from the
  # environment (D70). Not async: the tests change the application
  # environment, which the whole VM shares.
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]
  import Swoosh.TestAssertions

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.Adapters.Swoosh.SignInMailer
  alias LoyaltyEngine.Identity.UserToken
  alias LoyaltyEngine.Imports
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore

  setup :verify_on_exit!

  test "[BE_11_4] a personal token lasts as configured, and asks for at most the configured days" do
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    LoyaltyEngine.DataCase.stub_audit_log()
    {:ok, user} = Identity.register_user(%{email: "ada@example.com"})
    put_setting(LoyaltyEngine.Identity, :personal_token_validity_s, 3_600)
    put_setting(LoyaltyEngine.Identity, :personal_token_max_validity_days, 7)
    before = DateTime.utc_now()

    assert {:ok, %{token: token}} =
             Identity.create_personal_token(user, %{name: "CLI"}, test_actor())

    assert DateTime.diff(token.expires_at, before, :minute) == 60

    assert {:ok, _created} =
             Identity.create_personal_token(user, %{name: "CI", expires_in_days: 7}, test_actor())

    assert Identity.create_personal_token(user, %{name: "CI", expires_in_days: 8}, test_actor()) ==
             {:error, {:invalid, %{expires_in_days: :out_of_range}}}

    assert {Identity.personal_token_validity_s(), Identity.max_personal_token_days()} ==
             {3_600, 7}
  end

  @customer ~s({"record":"customer","customerReference":"C-1","name":"Ada","email":"ada@example.com"})

  test "[BE_11_9] rejects an import file over the configured size or number of lines" do
    put_setting(LoyaltyEngine.Imports, :max_lines, 2)

    assert {:ok, [_one, _two]} = Imports.read_file(@customer <> "\n" <> @customer)

    assert Imports.read_file(Enum.join([@customer, @customer, @customer], "\n")) ==
             {:error, :too_many_lines}

    put_setting(LoyaltyEngine.Imports, :max_bytes, byte_size(@customer))

    assert {:ok, [_one]} = Imports.read_file(@customer)
    assert Imports.read_file(@customer <> " ") == {:error, :file_too_large}
    assert Imports.max_bytes() == byte_size(@customer)
  end

  describe "the sign-in credentials" do
    setup do
      stub_with_adapter(UserStore)
      stub_with_adapter(TokenStore)
      stub_with_adapter(MemberStore)
      stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)
      {:ok, user} = Identity.register_user(%{email: "ada@example.com"})
      %{user: user}
    end

    test "[BE_11_9] last as long as configured", %{user: user} do
      put_setting(LoyaltyEngine.Identity, :sign_in_link_validity_s, 60)
      put_setting(LoyaltyEngine.Identity, :session_validity_s, 120)

      {fresh, fresh_hash} = UserToken.generate()
      {stale, stale_hash} = UserToken.generate()
      :ok = TokenStore.insert_link(user, fresh_hash)
      :ok = TokenStore.insert_link(user, stale_hash)
      age(stale_hash, 61)

      assert Identity.sign_in(stale) == {:error, :invalid_link}
      assert {:ok, %{session_token: session}} = Identity.sign_in(fresh)
      assert Identity.session_validity_s() == 120

      assert {:ok, _user} = Identity.authenticate(:session, session)
      age(UserToken.hash(session), 121)
      assert Identity.authenticate(:session, session) == {:error, :unauthenticated}
    end
  end

  test "[BE_11_9] states each link's configured validity in its email" do
    put_setting(LoyaltyEngine.Identity, :sign_in_link_validity_s, 3_600)
    put_setting(LoyaltyEngine.Identity, :invitation_validity_s, 86_400)
    put_setting(LoyaltyEngine.Identity, :email_verification_validity_s, 90)

    :ok = SignInMailer.deliver("ada@example.com", "https://app.test/sign-in#token=a")
    assert_email_sent(fn email -> assert email.text_body =~ "within 1 hour." end)

    :ok = SignInMailer.deliver_invitation("ada@example.com", "https://app.test/#b", "Acme")
    assert_email_sent(fn email -> assert email.text_body =~ "within 1 day." end)

    :ok = SignInMailer.deliver_operator_invitation("ada@example.com", "https://app.test/#c")
    assert_email_sent(fn email -> assert email.text_body =~ "within 1 day." end)

    :ok = SignInMailer.deliver_email_verification("ada@example.com", "https://app.test/#d")
    assert_email_sent(fn email -> assert email.text_body =~ "within 90 seconds." end)

    put_setting(LoyaltyEngine.Identity, :invitation_validity_s, 3 * 86_400)
    :ok = SignInMailer.deliver_operator_invitation("ada@example.com", "https://app.test/#e")
    assert_email_sent(fn email -> assert email.text_body =~ "within 3 days." end)
  end

  defp age(hash, seconds) do
    Repo.query!(
      "UPDATE identity.users_tokens SET inserted_at = now() - make_interval(secs => $2) " <>
        "WHERE token_hash = $1",
      [hash, seconds]
    )
  end

  # Replaces one setting of a capability until the test ends.
  defp put_setting(capability, key, value) do
    previous = Application.fetch_env!(:loyalty_engine, capability)
    Application.put_env(:loyalty_engine, capability, Keyword.put(previous, key, value))
    on_exit(fn -> Application.put_env(:loyalty_engine, capability, previous) end)
  end
end
