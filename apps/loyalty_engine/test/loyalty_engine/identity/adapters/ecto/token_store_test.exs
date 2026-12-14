defmodule LoyaltyEngine.Identity.Adapters.Ecto.TokenStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Identity.UserToken
  alias LoyaltyEngine.SqlConstraints

  setup do
    {:ok, user: register!("owner.t04@example.com")}
  end

  defp register!(email) do
    {:ok, user} = UserStore.register(User.registration_changeset(%{email: email}))
    user
  end

  defp hash, do: :crypto.strong_rand_bytes(32)
  defp ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds)
  defp in_a_day, do: DateTime.add(DateTime.utc_now(), 1, :day)

  test "[BE_7_5] neither finds nor deletes a personal token", %{user: user} do
    personal = :crypto.strong_rand_bytes(32)
    {:ok, _token} = TokenStore.insert_personal(user, personal, "CLI", in_a_day())

    assert TokenStore.fetch_session_user(personal, ago(60)) == {:error, :not_found}
    assert TokenStore.delete_session(personal) == :ok
    assert Repo.aggregate(UserToken, :count) == 1
  end

  test "[BE_7_5] redeems a link token once, while it is valid", %{user: user} do
    token_hash = hash()
    :ok = TokenStore.insert_link(user, token_hash)

    assert TokenStore.redeem_link(token_hash, ago(900)) == {:ok, user}
    assert TokenStore.redeem_link(token_hash, ago(900)) == {:error, :not_found}
  end

  test "[BE_7_5] does not redeem an expired token, nor a session", %{user: user} do
    expired = hash()
    session = hash()
    :ok = TokenStore.insert_link(user, expired)
    :ok = TokenStore.insert_session(user, session)

    Repo.query!(
      "UPDATE identity.users_tokens SET inserted_at = now() - interval '901 seconds' WHERE token_hash = $1",
      [expired]
    )

    assert TokenStore.redeem_link(expired, ago(900)) == {:error, :not_found}
    assert TokenStore.redeem_link(session, ago(900)) == {:error, :not_found}
  end

  test "[BE_7_5] does not find the user of a session" do
    user = register!("ada.t04@example.com")
    session = hash()
    :ok = TokenStore.insert_session(user, session)

    assert TokenStore.fetch_personal_user(session, DateTime.utc_now()) == {:error, :not_found}
  end

  test "[BE_7_13] redeems an invitation once within its validity, apart from sign-in links", %{
    user: user
  } do
    invitation = hash()
    :ok = TokenStore.insert_invitation(user, invitation)

    assert TokenStore.redeem_link(invitation, ago(900)) == {:error, :not_found}
    assert TokenStore.redeem_invitation(invitation, ago(7 * 86_400)) == {:ok, user}
    assert TokenStore.redeem_invitation(invitation, ago(7 * 86_400)) == {:error, :not_found}
  end

  test "[BE_7_13] does not redeem an expired invitation", %{user: user} do
    expired = hash()
    :ok = TokenStore.insert_invitation(user, expired)

    Repo.query!(
      "UPDATE identity.users_tokens SET inserted_at = now() - interval '8 days' WHERE token_hash = $1",
      [expired]
    )

    assert TokenStore.redeem_invitation(expired, ago(7 * 86_400)) == {:error, :not_found}
  end

  test "[BE_8_20] records the sign-in of a new session, and finds its user until it expires or is deleted",
       %{user: user} do
    session = :crypto.strong_rand_bytes(32)
    :ok = TokenStore.insert_session(user, session)

    assert {:ok, %User{last_signed_in_at: %DateTime{}} = signed_in} =
             TokenStore.fetch_session_user(session, ago(60))

    assert signed_in.public_id == user.public_id
    assert TokenStore.fetch_session_user(session, ago(60)) == {:ok, signed_in}

    Repo.query!(
      "UPDATE identity.users_tokens SET inserted_at = now() - interval '61 seconds' WHERE token_hash = $1",
      [session]
    )

    assert TokenStore.fetch_session_user(session, ago(60)) == {:error, :not_found}

    assert TokenStore.delete_session(session) == :ok
    assert Repo.aggregate(UserToken, :count) == 0
  end

  test "[BE_9_7] the database keeps an email exactly in email verifications", %{user: user} do
    insert =
      "INSERT INTO identity.users_tokens (public_id, user_id, context, token_hash, email, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, $2, $3, $4, now())"

    without_email = [user.id, "email_verification", hash(), nil]
    with_email = [user.id, "sign_in_link", hash(), "ada.t04@example.com"]

    assert SqlConstraints.error_code(insert, without_email) == :check_violation
    assert SqlConstraints.error_code(insert, with_email) == :check_violation
  end

  test "[BE_11_4] finds the user of a personal token until it expires, whatever its age" do
    user = register!("ada.t04@example.com")
    personal = hash()
    expires_at = in_a_day()
    {:ok, token} = TokenStore.insert_personal(user, personal, "CLI", expires_at)

    Repo.query!(
      "UPDATE identity.users_tokens SET inserted_at = now() - interval '400 days' WHERE token_hash = $1",
      [personal]
    )

    assert token.expires_at == expires_at
    assert TokenStore.fetch_personal_user(personal, DateTime.utc_now()) == {:ok, user}
    assert TokenStore.fetch_personal_user(personal, expires_at) == {:error, :not_found}
    assert [%UserToken{expires_at: ^expires_at}] = TokenStore.list_personal(user)
  end

  test "[BE_11_4] the database keeps an expiry exactly in personal tokens", %{user: user} do
    insert =
      "INSERT INTO identity.users_tokens (public_id, user_id, context, token_hash, name, expires_at, inserted_at) " <>
        "VALUES (gen_random_uuid(), $1, $2, $3, $4, $5, now())"

    without_expiry = [user.id, "personal", hash(), "CLI", nil]
    with_expiry = [user.id, "session", hash(), nil, in_a_day()]

    assert SqlConstraints.error_code(insert, without_expiry) == :check_violation
    assert SqlConstraints.error_code(insert, with_expiry) == :check_violation
  end

  test "[BE_11_29] lists and deletes only the tokens of their user, returning the deleted one" do
    ada = register!("ada.t04@example.com")
    grace = register!("grace.t04@example.com")
    {:ok, first} = TokenStore.insert_personal(ada, hash(), "CLI", in_a_day())
    {:ok, second} = TokenStore.insert_personal(ada, hash(), "httpyac", in_a_day())
    :ok = TokenStore.insert_session(ada, hash())
    {:ok, other} = TokenStore.insert_personal(grace, hash(), "CLI", in_a_day())

    assert ada |> TokenStore.list_personal() |> Enum.map(& &1.name) == ["CLI", "httpyac"]
    assert TokenStore.delete_personal(ada, other.public_id) == {:error, :not_found}
    assert {:ok, deleted} = TokenStore.delete_personal(ada, first.public_id)
    assert deleted.public_id == first.public_id
    assert ada |> TokenStore.list_personal() |> Enum.map(& &1.public_id) == [second.public_id]
  end
end
