defmodule LoyaltyEngine.Identity do
  @moduledoc """
  Public facade of the identity context, which owns the users, their sign-in
  links, sessions, and personal tokens, and the partners' API keys (D42,
  D47). People sign in with magic links: a user asks for a link by email, and
  the token of that link becomes a session. Tools authenticate with personal
  tokens, and partner systems with their partner's API keys. Only hashes of
  the secrets are stored. Each function that changes state on a user's
  request takes its actor and records the change in the audit log (D57).
  """

  # Identity records its changes in Audit, which calls nothing back.
  use Boundary,
    deps: [LoyaltyEngine.Audit, LoyaltyEngine.Infrastructure],
    exports: [ApiKey, User, UserToken, Ports.MemberLookup]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity.ApiKey
  alias LoyaltyEngine.Identity.UseCases.AddEmail
  alias LoyaltyEngine.Identity.UseCases.Authenticate
  alias LoyaltyEngine.Identity.UseCases.AuthenticateApiKey
  alias LoyaltyEngine.Identity.UseCases.InviteUser
  alias LoyaltyEngine.Identity.UseCases.ListPartnerUsers
  alias LoyaltyEngine.Identity.UseCases.ManageApiKeys
  alias LoyaltyEngine.Identity.UseCases.ManageDemoLinks
  alias LoyaltyEngine.Identity.UseCases.ManageOperators
  alias LoyaltyEngine.Identity.UseCases.ManagePersonalTokens
  alias LoyaltyEngine.Identity.UseCases.RegisterUser
  alias LoyaltyEngine.Identity.UseCases.RequestSignInLink
  alias LoyaltyEngine.Identity.UseCases.SignIn
  alias LoyaltyEngine.Identity.UseCases.VerifyEmail
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Identity.UserToken

  @doc """
  Registers a user from an `:email`, an optional `:operator` flag, and an
  optional `:partner_id`, the public id of the partner whose staff the user
  is. Users are created by an operator's task, not by signing up (D42).
  Returns `{:error, :partner_not_found}` for a partner that does not exist.
  """
  @spec register_user(term()) :: {:ok, User.t()} | {:error, RegisterUser.error()}
  defdelegate register_user(attrs), to: RegisterUser, as: :call

  @doc """
  Emails a new user an invitation to sign in for the named partner, with a
  link valid once for the configured time (D51, D70). A failed delivery is
  only logged.
  """
  @spec invite_user(User.t(), String.t()) :: :ok
  defdelegate invite_user(user, partner_name), to: InviteUser, as: :call

  @doc "The roles of a user (D42)."
  @spec roles(User.t()) :: [User.role()]
  defdelegate roles(user), to: User

  @doc "The public ids of the members the user is (D67)."
  @spec member_ids(User.t()) :: [Ecto.UUID.t()]
  defdelegate member_ids(user), to: User

  @doc """
  Whether the user manages the partner's settings, such as its webhook
  endpoint: its own users and operators (D52).
  """
  @spec manages_partner?(User.t(), Ecto.UUID.t()) :: boolean()
  defdelegate manages_partner?(user, partner_id), to: User

  @doc """
  Emails a sign-in link to the user with this email, without regard to case,
  registering one for a member who has none yet (D67). It returns `:ok` whether the user exists or not, and when the email cannot
  be sent, so the answer never reveals who has an account.
  """
  @spec request_sign_in_link(term()) :: :ok | {:error, {:invalid, %{email: :required}}}
  defdelegate request_sign_in_link(email), to: RequestSignInLink, as: :call

  @doc """
  Exchanges the token of a sign-in link, valid once, an invitation's, or a
  demo link's (D65), for a session token, each valid for the configured time
  (D70), and says which it was. It links the user to the member of their
  email, which gives them the member role (D67). A sign-in with a demo link
  records its operator's `signed_in_with_demo_link`.
  """
  @spec sign_in(term()) :: {:ok, SignIn.signed_in()} | {:error, :invalid_link}
  defdelegate sign_in(token), to: SignIn, as: :call

  @doc """
  Emails a link, valid once for the configured time, that verifies another
  email of the user (D67). It returns `:ok` whether a member has the email or
  not, and when the email cannot be sent.
  """
  @spec add_email(User.t(), term()) :: :ok | {:error, AddEmail.error()}
  defdelegate add_email(user, email), to: AddEmail, as: :call

  @doc """
  Verifies an email with the token of its link and links the user to the
  member enrolled with it, if any, without merging members (D67).
  """
  @spec verify_email(term()) :: {:ok, User.t()} | {:error, :invalid_link}
  defdelegate verify_email(token), to: VerifyEmail, as: :call

  @doc "Finds the user of a session or personal token."
  @spec authenticate(Authenticate.kind(), term()) :: {:ok, User.t()} | {:error, :unauthenticated}
  defdelegate authenticate(kind, token), to: Authenticate, as: :call

  @doc "How long a session lasts, in seconds."
  @spec session_validity_s() :: pos_integer()
  defdelegate session_validity_s(), to: SignIn

  @doc "Ends the session of a session token."
  @spec sign_out(String.t()) :: :ok
  defdelegate sign_out(session_token), to: SignIn, as: :sign_out

  @doc """
  Creates a personal token with a `:name` for a user's tools, which expires
  after `:expires_in_days`, or after the configured validity when it is `nil`
  (step 11.4), and records the actor's `personal_token_created`. Its secret is
  returned only here.
  """
  @spec create_personal_token(User.t(), term(), Actor.t()) ::
          {:ok, ManagePersonalTokens.created()} | {:error, {:invalid, UserToken.errors()}}
  defdelegate create_personal_token(user, attrs, actor), to: ManagePersonalTokens, as: :create

  @doc """
  Lists a user's personal tokens, oldest first, without their secrets,
  expired ones included.
  """
  @spec list_personal_tokens(User.t()) :: [UserToken.t()]
  defdelegate list_personal_tokens(user), to: ManagePersonalTokens, as: :list

  @doc "How long a personal token lasts when its user asks for no validity, in seconds (step 11.4)."
  @spec personal_token_validity_s() :: pos_integer()
  defdelegate personal_token_validity_s(), to: ManagePersonalTokens, as: :default_validity_s

  @doc "The most days that a personal token may last (step 11.4)."
  @spec max_personal_token_days() :: pos_integer()
  defdelegate max_personal_token_days(), to: ManagePersonalTokens, as: :max_validity_days

  @doc """
  The users of a partner, oldest first, to one of them or to an operator;
  `:not_allowed` to anyone else (D59).
  """
  @spec list_partner_users(User.t(), Ecto.UUID.t()) :: {:ok, [User.t()]} | {:error, :not_allowed}
  defdelegate list_partner_users(viewer, partner_id), to: ListPartnerUsers, as: :call

  @doc """
  Makes the operator of the email a permanent demo link, from the release
  console (D65): it registers the operator, or gives the role to a user of
  no role, and replaces their link. The link's URL is returned only here. A
  partner user's email answers `{:error, :email_taken}`.
  """
  @spec create_demo_link(term()) ::
          {:ok, ManageDemoLinks.created()} | {:error, ManageDemoLinks.error()}
  defdelegate create_demo_link(email), to: ManageDemoLinks, as: :create

  @doc "Deletes the demo link of the user with the email, from the release console (D65)."
  @spec delete_demo_link(String.t()) :: :ok | {:error, :not_found}
  defdelegate delete_demo_link(email), to: ManageDemoLinks, as: :delete

  @doc "The operators, oldest first, to an operator; `:not_allowed` to anyone else (D64)."
  @spec list_operators(User.t()) :: {:ok, [User.t()]} | {:error, :not_allowed}
  defdelegate list_operators(viewer), to: ManageOperators, as: :list

  @doc """
  Invites an operator with an `:email`, on behalf of an operator (D64): it
  registers them, or makes a user of no role, such as a revoked operator, one
  again, emails them an invitation valid once for the configured time, and
  records the actor's `operator_invited`. An email of another user answers
  `{:error, :email_taken}`.
  """
  @spec invite_operator(User.t(), term(), Actor.t()) ::
          {:ok, User.t()} | {:error, ManageOperators.invite_error()}
  defdelegate invite_operator(inviter, attrs, actor), to: ManageOperators, as: :invite

  @doc """
  Revokes another operator by public id, on behalf of an operator who still
  is one (D64): it takes the role away and ends every session and token of
  the user, and records the actor's `operator_revoked`. Revoking oneself
  answers `{:error, :self}`.
  """
  @spec revoke_operator(User.t(), term(), Actor.t()) ::
          {:ok, User.t()} | {:error, ManageOperators.revoke_error()}
  defdelegate revoke_operator(revoker, public_id, actor), to: ManageOperators, as: :revoke

  @doc """
  Revokes one of a user's personal tokens by public id, records the actor's
  `personal_token_revoked`, and returns the token as it was.
  """
  @spec revoke_personal_token(User.t(), term(), Actor.t()) ::
          {:ok, UserToken.t()} | {:error, :not_found}
  defdelegate revoke_personal_token(user, public_id, actor),
    to: ManagePersonalTokens,
    as: :revoke

  @doc """
  Creates an API key with a `:name`, and optional `:allowed_ips`, the address
  ranges it may be used from, for a partner, by one of its users or an
  operator, who acts for any partner (D52); the key records who created it,
  and the audit log the actor's `api_key_created`. Its secret,
  `le_live_<id>_<secret>`, is returned only here. Any other user gets
  `{:error, :not_allowed}`.
  """
  @spec create_api_key(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, ManageApiKeys.created()}
          | {:error, {:invalid, ApiKey.errors()} | ManageApiKeys.not_allowed()}
  defdelegate create_api_key(user, partner_id, attrs, actor), to: ManageApiKeys, as: :create

  @doc "Lists a partner's API keys, revoked ones included, oldest first, as `create_api_key/4` allows."
  @spec list_api_keys(User.t(), Ecto.UUID.t()) ::
          {:ok, [ApiKey.t()]} | {:error, ManageApiKeys.not_allowed()}
  defdelegate list_api_keys(user, partner_id), to: ManageApiKeys, as: :list

  @doc """
  Revokes a partner's API key by public id, as `create_api_key/4` allows,
  recording who revoked it and the actor's `api_key_revoked`. Revoking a
  revoked key keeps its first revocation.
  """
  @spec revoke_api_key(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, ApiKey.t()} | {:error, :not_found | ManageApiKeys.not_allowed()}
  defdelegate revoke_api_key(user, partner_id, public_id, actor), to: ManageApiKeys, as: :revoke

  @doc """
  Replaces the address ranges of a partner's active API key by public id with
  `:allowed_ips`, as `create_api_key/4` allows; an empty list allows any
  address, and records the actor's `api_key_allowed_ips_set`. A revoked key
  answers `{:error, :revoked}`.
  """
  @spec set_api_key_allowed_ips(User.t(), Ecto.UUID.t(), term(), term(), Actor.t()) ::
          {:ok, ApiKey.t()}
          | {:error,
             {:invalid, ApiKey.errors()} | :revoked | :not_found | ManageApiKeys.not_allowed()}
  defdelegate set_api_key_allowed_ips(user, partner_id, public_id, attrs, actor),
    to: ManageApiKeys,
    as: :set_allowed_ips

  @doc """
  Archives a partner's revoked API key by public id, as `create_api_key/4`
  allows: the partner's deletion for good, which leaves every list while its
  transactions still name it, and records the actor's `api_key_archived`. A
  key not yet revoked answers `{:error, :active}`.
  """
  @spec archive_api_key(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, ApiKey.t()} | {:error, :active | :not_found | ManageApiKeys.not_allowed()}
  defdelegate archive_api_key(user, partner_id, public_id, actor),
    to: ManageApiKeys,
    as: :archive

  @doc "The most address ranges an API key may be limited to (step 11.3)."
  @spec max_allowed_ips() :: pos_integer()
  defdelegate max_allowed_ips(), to: ApiKey

  @doc "Whether a bearer token is an API key's secret, by its `le_live_` prefix."
  @spec api_key?(term()) :: boolean()
  defdelegate api_key?(token), to: ApiKey

  @doc """
  Finds the active API key of a secret used from the client's address, `nil`
  when it is not known, and records its use. A revoked or unknown key returns
  `{:error, :unauthenticated}`, and a key limited to address ranges used from
  any other address `{:error, :address_not_allowed}`.
  """
  @spec authenticate_api_key(term(), :inet.ip_address() | nil) ::
          {:ok, ApiKey.t()} | {:error, :unauthenticated | :address_not_allowed}
  defdelegate authenticate_api_key(secret, address), to: AuthenticateApiKey, as: :call
end
