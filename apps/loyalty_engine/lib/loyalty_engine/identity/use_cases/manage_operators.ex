defmodule LoyaltyEngine.Identity.UseCases.ManageOperators do
  @moduledoc """
  Use case by which an operator manages the operators (D64): any operator
  lists them, invites one by email, and revokes another.

  Inviting registers an operator, or makes a user of no role, such as a
  revoked operator, one again, and emails them an invitation after the
  outermost transaction commits. Revoking takes the role away and deletes
  every token of the user, so their sessions and personal tokens stop
  working at once. No one revokes themselves, and the revoker must still be
  an operator when the revocation runs: both users are locked first, so two
  operators who revoke each other at once leave one of them, and the
  platform always keeps an operator.

  Inviting and revoking record the actor's `operator_invited` and
  `operator_revoked` in the audit log in the same transaction, for no
  partner, each time, since an operator can be revoked and invited again
  (D57, D58); each whole use case runs as the audited change.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity.Ports.OperatorRoster
  alias LoyaltyEngine.Identity.Ports.UserRegistrar
  alias LoyaltyEngine.Identity.UseCases.InviteUser
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.Transaction

  @typedoc "Why an invitation was rejected."
  @type invite_error :: {:invalid, User.errors()} | :email_taken | :not_allowed

  @typedoc "Why a revocation was rejected."
  @type revoke_error :: :self | :not_found | :not_allowed

  @doc "The operators, oldest first, to an operator."
  @spec list(User.t()) :: {:ok, [User.t()]} | {:error, :not_allowed}
  def list(%User{operator: true}), do: {:ok, operator_roster().list_operators()}
  def list(%User{}), do: {:error, :not_allowed}

  @doc "Invites an operator with an `:email`, on behalf of an operator."
  @spec invite(User.t(), term(), Actor.t()) :: {:ok, User.t()} | {:error, invite_error()}
  def invite(%User{} = inviter, attrs, actor),
    do:
      Audit.record_with(
        :operator_invited,
        actor,
        fn -> invite_checked(inviter, attrs) end,
        &entry/1
      )

  @doc "Revokes the operator with the public id, on behalf of another operator."
  @spec revoke(User.t(), term(), Actor.t()) :: {:ok, User.t()} | {:error, revoke_error()}
  def revoke(%User{} = revoker, public_id, actor),
    do:
      Audit.record_with(
        :operator_revoked,
        actor,
        fn -> revoke_checked(revoker, public_id) end,
        &entry/1
      )

  defp invite_checked(%User{operator: true}, attrs) do
    changeset = User.registration_changeset(%{email: email_of(attrs), operator: true})

    if changeset.valid?,
      do: register_and_invite(changeset),
      else: {:error, {:invalid, User.error_codes(changeset)}}
  end

  defp invite_checked(%User{}, _attrs), do: {:error, :not_allowed}

  defp revoke_checked(%User{public_id: public_id}, public_id), do: {:error, :self}

  defp revoke_checked(%User{operator: true} = revoker, public_id) do
    case Ecto.UUID.cast(public_id) do
      {:ok, public_id} -> revoke_locked(revoker, public_id)
      :error -> {:error, :not_found}
    end
  end

  defp revoke_checked(%User{}, _public_id), do: {:error, :not_allowed}

  # The audit entry: an operator belongs to no partner, and the same user may
  # be invited and revoked again, so each is recorded with the user (D58).
  defp entry(operator),
    do: {nil, {:user, :each_time}, %{user_id: operator.public_id, email: operator.email}}

  defp revoke_locked(revoker, public_id) do
    locked = operator_roster().lock_operators([revoker.public_id, public_id])

    cond do
      not Enum.any?(locked, &(&1.public_id == revoker.public_id)) -> {:error, :not_allowed}
      operator = Enum.find(locked, &(&1.public_id == public_id)) -> {:ok, revoke!(operator)}
      true -> {:error, :not_found}
    end
  end

  defp revoke!(operator), do: operator_roster().revoke_operator(operator)

  defp register_and_invite(changeset) do
    with {:ok, operator} <- register(changeset) do
      Transaction.after_commit(fn -> :ok = InviteUser.operator(operator) end)
      {:ok, operator}
    end
  end

  # A user of no role, such as a revoked operator, becomes an operator again;
  # a new email is registered. Granting comes first, since a rejected insert
  # would abort the transaction.
  defp register(changeset) do
    with {:error, :not_found} <-
           operator_roster().grant_operator(Ecto.Changeset.get_change(changeset, :email)),
         do: user_registrar().register(changeset)
  end

  defp email_of(attrs) when is_map(attrs), do: attrs[:email]
  defp email_of(_attrs), do: nil

  @spec operator_roster() :: OperatorRoster.t()
  defp operator_roster, do: config(:operator_roster)

  @spec user_registrar() :: UserRegistrar.t()
  defp user_registrar, do: config(:user_registrar)

  defp config(key), do: Config.fetch!(LoyaltyEngine.Identity, key)
end
