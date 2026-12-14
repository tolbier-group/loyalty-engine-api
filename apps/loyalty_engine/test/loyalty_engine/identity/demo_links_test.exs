defmodule LoyaltyEngine.Identity.DemoLinksTest do
  # Not async: one test turns the demo links off for the whole application.
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import Ecto.Query, only: [from: 2]
  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]

  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Infrastructure.Repo

  setup :verify_on_exit!

  setup do
    # Each change of a user, a key, or a partner records an audit entry (D57).
    LoyaltyEngine.DataCase.stub_audit_log()
    stub_with_adapter(UserStore)
    stub_with_adapter(TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)
    :ok
  end

  defp token_of("https://app.test/sign-in#token=" <> token), do: token

  test "[BE_8_21] a demo link makes an operator, who signs in with it any number of times" do
    assert {:ok, %{user: user, url: url}} = Identity.create_demo_link(" demo@example.com ")
    assert {user.email, Identity.roles(user)} == {"demo@example.com", [:operator]}

    for _time <- 1..3 do
      assert {:ok, %{user: %{public_id: id}, via: :demo_link}} = Identity.sign_in(token_of(url))
      assert id == user.public_id
    end
  end

  test "[BE_8_21] gives an existing operator a link, and a new one replaces the old" do
    {:ok, operator} = Identity.register_user(%{email: "op@example.com", operator: true})

    assert {:ok, %{user: ^operator, url: old}} = Identity.create_demo_link("OP@example.com")
    assert {:ok, %{url: new}} = Identity.create_demo_link("op@example.com")

    assert Identity.sign_in(token_of(old)) == {:error, :invalid_link}
    assert {:ok, %{via: :demo_link}} = Identity.sign_in(token_of(new))
  end

  test "[BE_8_21] refuses an invalid email and a partner user's" do
    partner = LoyaltyEngine.SqlConstraints.insert_partner!("Demo Links Inc")
    {:ok, _ada} = Identity.register_user(%{email: "ada@demo.example", partner_id: partner})

    assert Identity.create_demo_link("nope") == {:error, {:invalid, %{email: :invalid_format}}}
    assert Identity.create_demo_link("ada@demo.example") == {:error, :email_taken}
  end

  test "[BE_8_21] a deleted link, or a revoked operator's, signs in no more" do
    {:ok, %{url: url}} = Identity.create_demo_link("demo@example.com")
    {:ok, %{user: other, url: other_url}} = Identity.create_demo_link("other@example.com")
    {:ok, revoker} = Identity.register_user(%{email: "op@example.com", operator: true})

    assert Identity.delete_demo_link("Demo@example.com") == :ok
    assert Identity.sign_in(token_of(url)) == {:error, :invalid_link}
    assert Identity.delete_demo_link("demo@example.com") == {:error, :not_found}
    assert Identity.delete_demo_link("nobody@example.com") == {:error, :not_found}

    {:ok, _revoked} = Identity.revoke_operator(revoker, other.public_id, test_actor())
    assert Identity.sign_in(token_of(other_url)) == {:error, :invalid_link}
  end

  test "[BE_8_21] no demo link signs in while they are switched off" do
    {:ok, %{url: url}} = Identity.create_demo_link("demo@example.com")
    config = Application.fetch_env!(:loyalty_engine, Identity)
    on_exit(fn -> Application.put_env(:loyalty_engine, Identity, config) end)

    Application.put_env(
      :loyalty_engine,
      Identity,
      Keyword.put(config, :demo_links_enabled, false)
    )

    assert Identity.sign_in(token_of(url)) == {:error, :invalid_link}

    Application.put_env(:loyalty_engine, Identity, Keyword.put(config, :demo_links_enabled, true))
    assert {:ok, %{via: :demo_link}} = Identity.sign_in(token_of(url))
  end

  test "[BE_11_30] records each sign-in with a demo link as its operator, and no failed one" do
    {:ok, %{user: user, url: url}} = Identity.create_demo_link("demo.t30@example.com")
    {:ok, _signed_in} = Identity.sign_in(token_of(url))
    {:ok, _signed_in} = Identity.sign_in(token_of(url))
    assert Identity.sign_in("unknown") == {:error, :invalid_link}

    signed_in =
      Repo.all(
        from e in Entry,
          where: e.action == :signed_in_with_demo_link,
          order_by: e.id,
          select: {e.actor_type, e.actor_id, e.actor_label, e.partner_id, e.details}
      )

    entry = {:user, user.public_id, user.email, nil, %{"email" => user.email}}
    assert signed_in == [entry, entry]
  end
end
