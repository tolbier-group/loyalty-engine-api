defmodule LoyaltyEngine.Identity.Adapters.Ecto.TokenStore do
  @moduledoc """
  Ecto store of the users' tokens in `users_tokens`, one context each:
  sign-in links, invitations (D51), sessions, personal tokens (D42), demo
  links (D65), and email verifications (D67). It implements the
  `SignInLinkIssuer`, `InvitationIssuer`, `SessionStarter`, `TokenVerifier`,
  `PersonalTokenManager`, `DemoLinkManager`, and `EmailVerifier` ports, and
  `MemberLinker`, storing the users' links to members (D67). Every user it
  returns has their links loaded. Every token is stored by
  the hash of its secret. Redeeming a link or an invitation deletes it with
  one `DELETE ... RETURNING`, so two requests cannot both use it. A user
  lists and deletes only their own personal tokens. Emails are compared
  without regard to case, as the unique index on `lower(email)` does.
  """

  @behaviour LoyaltyEngine.Identity.Ports.DemoLinkManager
  @behaviour LoyaltyEngine.Identity.Ports.EmailVerifier
  @behaviour LoyaltyEngine.Identity.Ports.InvitationIssuer
  @behaviour LoyaltyEngine.Identity.Ports.MemberLinker
  @behaviour LoyaltyEngine.Identity.Ports.PersonalTokenManager
  @behaviour LoyaltyEngine.Identity.Ports.SessionStarter
  @behaviour LoyaltyEngine.Identity.Ports.SignInLinkIssuer
  @behaviour LoyaltyEngine.Identity.Ports.TokenVerifier

  import Ecto.Query, only: [from: 2]

  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Identity.UserMember
  alias LoyaltyEngine.Identity.UserToken
  alias LoyaltyEngine.Infrastructure.Repo

  @impl true
  @spec fetch_user_by_email(String.t()) :: {:ok, User.t()} | {:error, :not_found}
  def fetch_user_by_email(email) do
    case Repo.one(from u in User, where: fragment("lower(?)", u.email) == ^String.downcase(email)) do
      %User{} = user -> {:ok, with_links(user)}
      nil -> {:error, :not_found}
    end
  end

  @impl true
  @spec insert_link(User.t(), binary()) :: :ok
  def insert_link(user, hash), do: insert!(user, :sign_in_link, hash)

  @impl true
  @spec insert_invitation(User.t(), binary()) :: :ok
  def insert_invitation(user, hash), do: insert!(user, :invitation, hash)

  @impl true
  @spec redeem_link(binary(), DateTime.t()) :: {:ok, User.t()} | {:error, :not_found}
  def redeem_link(hash, valid_since), do: redeem(:sign_in_link, hash, valid_since)

  @impl true
  @spec redeem_invitation(binary(), DateTime.t()) :: {:ok, User.t()} | {:error, :not_found}
  def redeem_invitation(hash, valid_since), do: redeem(:invitation, hash, valid_since)

  @impl true
  @spec insert_email_verification(User.t(), String.t(), binary(), DateTime.t()) :: :ok
  def insert_email_verification(%User{id: user_id}, email, hash, valid_since) do
    Repo.delete_all(
      from t in UserToken,
        where: t.context == :email_verification and t.inserted_at < ^valid_since
    )

    %UserToken{user_id: user_id, context: :email_verification, token_hash: hash, email: email}
    |> Repo.insert!()

    :ok
  end

  @impl true
  @spec redeem_email_verification(binary(), DateTime.t()) ::
          {:ok, User.t(), String.t()} | {:error, :not_found}
  def redeem_email_verification(hash, valid_since) do
    query = from t in valid(:email_verification, hash, valid_since), select: {t.user_id, t.email}

    case Repo.delete_all(query) do
      {1, [{user_id, email}]} -> {:ok, User |> Repo.get!(user_id) |> with_links(), email}
      {0, []} -> {:error, :not_found}
    end
  end

  @impl true
  @spec link_member(User.t(), Ecto.UUID.t()) :: User.t()
  def link_member(%User{id: user_id} = user, member_id) do
    Repo.insert!(%UserMember{user_id: user_id, member_id: member_id},
      on_conflict: :nothing,
      conflict_target: [:user_id, :member_id]
    )

    Repo.preload(user, [user_members: by_link()], force: true)
  end

  @impl true
  @spec insert_session(User.t(), binary()) :: :ok
  def insert_session(%User{id: id} = user, hash) do
    :ok = insert!(user, :session, hash)

    {1, _users} =
      Repo.update_all(from(u in User, where: u.id == ^id),
        set: [last_signed_in_at: DateTime.utc_now()]
      )

    :ok
  end

  @impl true
  @spec delete_session(binary()) :: :ok
  def delete_session(hash) do
    Repo.delete_all(valid(:session, hash, nil))
    :ok
  end

  @impl true
  @spec fetch_session_user(binary(), DateTime.t()) :: {:ok, User.t()} | {:error, :not_found}
  def fetch_session_user(hash, valid_since), do: fetch_user(:session, hash, valid_since)

  @impl true
  @spec fetch_personal_user(binary(), DateTime.t()) :: {:ok, User.t()} | {:error, :not_found}
  def fetch_personal_user(hash, now) do
    query =
      from t in valid(:personal, hash, nil),
        where: t.expires_at > ^now,
        join: u in assoc(t, :user),
        select: u

    fetch_one_user(query)
  end

  @impl true
  @spec insert_personal(User.t(), binary(), String.t(), DateTime.t()) :: {:ok, UserToken.t()}
  def insert_personal(%User{id: user_id}, hash, name, expires_at) do
    Repo.insert(%UserToken{
      user_id: user_id,
      context: :personal,
      token_hash: hash,
      name: name,
      expires_at: expires_at
    })
  end

  @impl true
  @spec list_personal(User.t()) :: [UserToken.t()]
  def list_personal(%User{} = user), do: Repo.all(from t in owned(user), order_by: t.id)

  @impl true
  @spec delete_personal(User.t(), Ecto.UUID.t()) :: {:ok, UserToken.t()} | {:error, :not_found}
  def delete_personal(%User{} = user, public_id) do
    case Repo.delete_all(from(t in owned(user), where: t.public_id == ^public_id, select: t)) do
      {1, [token]} -> {:ok, token}
      {0, []} -> {:error, :not_found}
    end
  end

  @impl true
  @spec replace_demo_link(User.t(), binary()) :: :ok
  def replace_demo_link(%User{} = user, hash) do
    {:ok, :ok} =
      Repo.transact(fn ->
        Repo.delete_all(demo_link_of(user))
        {:ok, insert!(user, :demo_link, hash)}
      end)

    :ok
  end

  @impl true
  @spec fetch_demo_user(binary()) :: {:ok, User.t()} | {:error, :not_found}
  def fetch_demo_user(hash) do
    query =
      from t in valid(:demo_link, hash, nil),
        join: u in assoc(t, :user),
        where: u.operator,
        select: u

    case Repo.one(query) do
      %User{} = user -> {:ok, with_links(user)}
      nil -> {:error, :not_found}
    end
  end

  @impl true
  @spec delete_demo_link(User.t()) :: :ok | {:error, :not_found}
  def delete_demo_link(%User{} = user) do
    case Repo.delete_all(demo_link_of(user)) do
      {1, _deleted} -> :ok
      {0, _none} -> {:error, :not_found}
    end
  end

  defp demo_link_of(%User{id: user_id}),
    do: from(t in UserToken, where: t.user_id == ^user_id and t.context == :demo_link)

  defp insert!(%User{id: user_id}, context, hash) do
    Repo.insert!(%UserToken{user_id: user_id, context: context, token_hash: hash})
    :ok
  end

  # The tokens of a context and hash, issued at or after `valid_since` unless it is `nil`.
  defp valid(context, hash, nil),
    do: from(t in UserToken, where: t.context == ^context and t.token_hash == ^hash)

  defp valid(context, hash, valid_since),
    do: from(t in valid(context, hash, nil), where: t.inserted_at >= ^valid_since)

  defp fetch_user(context, hash, valid_since) do
    fetch_one_user(
      from t in valid(context, hash, valid_since), join: u in assoc(t, :user), select: u
    )
  end

  defp fetch_one_user(query) do
    case Repo.one(query) do
      %User{} = user -> {:ok, with_links(user)}
      nil -> {:error, :not_found}
    end
  end

  defp redeem(context, hash, valid_since) do
    query = from t in valid(context, hash, valid_since), select: t.user_id

    case Repo.delete_all(query) do
      {1, [user_id]} -> {:ok, User |> Repo.get!(user_id) |> with_links()}
      {0, []} -> {:error, :not_found}
    end
  end

  defp owned(%User{id: user_id}),
    do: from(t in UserToken, where: t.user_id == ^user_id and t.context == :personal)

  defp with_links(user), do: Repo.preload(user, user_members: by_link())

  defp by_link, do: from(link in UserMember, order_by: link.id)
end
