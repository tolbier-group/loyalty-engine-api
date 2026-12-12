defmodule LoyaltyEngine.Identity.Adapters.Ecto.UserStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  import LoyaltyEngine.SqlConstraints, only: [insert_partner!: 1]

  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Identity.UserToken

  defp register!(email) do
    {:ok, user} = UserStore.register(User.registration_changeset(%{email: email}))
    user
  end

  test "[RM_7_5] registers a user with a public id and rejects an email taken in any case" do
    user = register!("ada.t05@example.com")

    assert {:ok, _uuid} = Ecto.UUID.cast(user.public_id)

    assert UserStore.register(User.registration_changeset(%{email: "ADA.t05@example.com"})) ==
             {:error, :email_taken}
  end

  test "[RM_7_5] finds a user by email without regard to case" do
    user = register!("ada.t05@example.com")

    assert TokenStore.fetch_user_by_email("Ada.t05@Example.com") == {:ok, user}
    assert TokenStore.fetch_user_by_email("grace.t05@example.com") == {:error, :not_found}
  end

  test "[RM_7_5] deleting a user deletes their tokens" do
    user = register!("ada.t05@example.com")
    :ok = TokenStore.insert_session(user, :crypto.strong_rand_bytes(32))

    Repo.delete!(user)

    assert Repo.aggregate(UserToken, :count) == 0
  end

  test "[RM_7_6] registers a partner user, and rejects a partner that does not exist" do
    partner = insert_partner!("Acme")
    changeset = &User.registration_changeset(%{email: &1, partner_id: &2})

    assert {:ok, %User{partner_id: ^partner}} =
             UserStore.register(changeset.("ada.t05@example.com", partner))

    assert {:error, :partner_not_found} =
             UserStore.register(changeset.("grace.t05@example.com", Ecto.UUID.generate()))
  end

  test "[RM_7_24] lists a partner's users, oldest first" do
    partner = insert_partner!("Users Inc")
    other = insert_partner!("Others Inc")

    [ada, lin] =
      for email <- ["ada.t05@users.example", "lin.t05@users.example"] do
        {:ok, user} =
          UserStore.register(User.registration_changeset(%{email: email, partner_id: partner}))

        user
      end

    {:ok, _other} =
      UserStore.register(
        User.registration_changeset(%{email: "kim.t05@others.example", partner_id: other})
      )

    _operator = register!("op.t05@example.com")

    assert UserStore.list_users_by_partner(partner) == [ada, lin]
  end
end
