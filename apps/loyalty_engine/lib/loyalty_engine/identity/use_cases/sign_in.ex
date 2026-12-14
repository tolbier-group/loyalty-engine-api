defmodule LoyaltyEngine.Identity.UseCases.SignIn do
  @moduledoc """
  Use case that exchanges the token of a sign-in link for a session (D42). In
  one transaction it redeems the link token, valid once, or an invitation's,
  valid once (D51), or uses an operator's demo link, valid any number of times
  while demo links are enabled (D65), and stores a new session token, whose
  secret only the caller receives. How long each works is configured (D70):
  15 minutes, 7 days, and 60 days by default. In the same transaction it
  links the user to the member of their email, if any, which gives them the
  member role (D67). Signing out deletes the session.

  Each sign-in with a demo link records its operator's
  `signed_in_with_demo_link` in the audit log in the same transaction, with
  their email, each time, since anyone who holds the link signs in as them
  (D65, D74). Other sign-ins are not recorded.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Identity.Ports.DemoLinkManager
  alias LoyaltyEngine.Identity.Ports.SessionStarter
  alias LoyaltyEngine.Identity.UseCases.LinkMember
  alias LoyaltyEngine.Identity.UseCases.ManageDemoLinks
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Identity.UserToken
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.Repo

  @typedoc "How the user signed in: an emailed link, an invitation, or a demo link."
  @type via :: :link | :invitation | :demo_link

  @typedoc "A signed-in user, the secret of their new session, and how they signed in."
  @type signed_in :: %{user: User.t(), session_token: String.t(), via: via()}

  @doc "Signs in with the token of a sign-in link."
  @spec call(term()) :: {:ok, signed_in()} | {:error, :invalid_link}
  def call(token) when is_binary(token) do
    Repo.transact(fn ->
      with {:ok, user, via} <- redeem(UserToken.hash(token)),
           do: start_session(user, via)
    end)
    |> case do
      {:ok, signed_in} -> {:ok, signed_in}
      {:error, :not_found} -> {:error, :invalid_link}
    end
  end

  def call(_token), do: {:error, :invalid_link}

  @doc "Deletes the session of a session token."
  @spec sign_out(String.t()) :: :ok
  def sign_out(session_token),
    do: session_starter().delete_session(UserToken.hash(session_token))

  @doc "The earliest issue time of a valid session."
  @spec session_valid_since() :: DateTime.t()
  def session_valid_since, do: since(session_validity_s())

  @doc "How long a session lasts, in seconds, for the cookie that carries it."
  @spec session_validity_s() :: pos_integer()
  def session_validity_s, do: Config.fetch!(LoyaltyEngine.Identity, :session_validity_s)

  # The operator of a demo link signs in as the actor of its entry.
  defp start_session(user, :demo_link) do
    Audit.record_with(
      :signed_in_with_demo_link,
      {:user, user.public_id, user.email},
      fn -> insert_session(user, :demo_link) end,
      fn _signed_in -> {nil, {:user, :each_time}, %{email: user.email}} end
    )
  end

  defp start_session(user, via), do: insert_session(user, via)

  defp insert_session(user, via) do
    user = LinkMember.call(user, user.email)
    {secret, hash} = UserToken.generate()
    :ok = session_starter().insert_session(user, hash)
    {:ok, %{user: user, session_token: secret, via: via}}
  end

  defp redeem(hash) do
    with {:error, :not_found} <-
           tagged(
             session_starter().redeem_link(hash, since(validity_s(:sign_in_link_validity_s))),
             :link
           ),
         {:error, :not_found} <-
           tagged(
             session_starter().redeem_invitation(hash, since(validity_s(:invitation_validity_s))),
             :invitation
           ),
         do: demo_user(hash)
  end

  defp demo_user(hash) do
    if ManageDemoLinks.enabled?(),
      do: tagged(demo_link_manager().fetch_demo_user(hash), :demo_link),
      else: {:error, :not_found}
  end

  defp tagged({:ok, user}, via), do: {:ok, user, via}
  defp tagged({:error, :not_found}, _via), do: {:error, :not_found}

  defp since(seconds), do: DateTime.add(DateTime.utc_now(), -seconds)

  defp validity_s(key), do: Config.fetch!(LoyaltyEngine.Identity, key)

  @spec session_starter() :: SessionStarter.t()
  defp session_starter, do: Config.fetch!(LoyaltyEngine.Identity, :session_starter)

  @spec demo_link_manager() :: DemoLinkManager.t()
  defp demo_link_manager, do: Config.fetch!(LoyaltyEngine.Identity, :demo_link_manager)
end
