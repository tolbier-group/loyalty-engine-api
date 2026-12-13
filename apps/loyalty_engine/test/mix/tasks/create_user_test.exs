defmodule Mix.Tasks.LoyaltyEngine.CreateUserTest do
  use LoyaltyEngine.DataCase, async: false

  @moduletag :integration

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias Mix.Tasks.LoyaltyEngine.CreateUser

  setup do
    stub_with_adapter(UserStore)
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "[BE_7_5] creates an operator with --operator" do
    CreateUser.run(["ada@example.com", "--operator"])

    assert_received {:mix_shell, :info, ["Created the user ada@example.com with roles: operator"]}
    assert {:ok, user} = TokenStore.fetch_user_by_email("ada@example.com")
    assert Identity.roles(user) == [:operator]
  end

  test "[BE_7_5] creates a user without roles by default" do
    CreateUser.run(["grace@example.com"])

    assert_received {:mix_shell, :info, ["Created the user grace@example.com with roles: none"]}
  end

  test "[BE_7_5] reports a taken or invalid email, and the usage" do
    CreateUser.run(["ada@example.com"])

    assert_raise Mix.Error, "The email is already used by another user", fn ->
      CreateUser.run(["ADA@example.com"])
    end

    assert_raise Mix.Error, "Invalid user: email invalid_format", fn ->
      CreateUser.run(["ada"])
    end

    assert_raise Mix.Error, ~r/Usage: mix loyalty_engine.create_user EMAIL/, fn ->
      CreateUser.run([])
    end
  end

  test "[BE_7_6] creates a partner user with --partner" do
    partner = LoyaltyEngine.Partners.demo_partner_id()
    CreateUser.run(["ada@example.com", "--partner", partner])

    assert_received {:mix_shell, :info,
                     ["Created the user ada@example.com with roles: partner_user"]}

    assert_raise Mix.Error, "The partner does not exist", fn ->
      CreateUser.run(["grace@example.com", "--partner", Ecto.UUID.generate()])
    end
  end
end
