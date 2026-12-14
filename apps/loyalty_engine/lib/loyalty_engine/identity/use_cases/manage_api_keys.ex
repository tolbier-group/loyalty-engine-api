defmodule LoyaltyEngine.Identity.UseCases.ManageApiKeys do
  @moduledoc """
  Use case that creates, lists, revokes, and archives the API keys of a
  partner, and replaces the address ranges an active key may be used from
  (D42, D47): its own users and operators, who act for any partner (D52),
  manage them, and each key records who created and who revoked it. The
  secret of a new key is returned only when it is created.

  Each change records the actor's `api_key_created`,
  `api_key_allowed_ips_set`, `api_key_revoked`, or `api_key_archived` in the
  audit log in the same transaction, with the key's name, and its address
  ranges when it is created limited to some or when they are replaced (D57,
  D58); each whole use case runs as the audited change.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Identity.ApiKey
  alias LoyaltyEngine.Identity.Ports.ApiKeyManager
  alias LoyaltyEngine.Identity.User
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.PublicId

  @typedoc "A new key and its secret, which is returned only once."
  @type created :: %{api_key: ApiKey.t(), secret: String.t()}

  @typedoc "Why a user may not manage a partner's keys."
  @type not_allowed :: :not_allowed

  @doc """
  Creates a key of the partner with a name and, optionally, the address ranges
  it may be used from, recording the user who creates it.
  """
  @spec create(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, created()} | {:error, {:invalid, ApiKey.errors()} | not_allowed()}
  def create(user, partner_id, attrs, actor) do
    Audit.record_with(
      :api_key_created,
      actor,
      fn -> insert(user, partner_id, attrs) end,
      &entry(&1.api_key, created_details(&1.api_key))
    )
  end

  defp insert(user, partner_id, attrs) do
    with :ok <- allowed(user, partner_id) do
      generated = ApiKey.generate()
      changeset = ApiKey.create_changeset(partner_id, generated, user.public_id, attrs)

      if changeset.valid? do
        {:ok, api_key} = api_key_manager().insert(changeset)
        {:ok, %{api_key: api_key, secret: generated.secret}}
      else
        {:error, {:invalid, ApiKey.error_codes(changeset)}}
      end
    end
  end

  @doc "Lists the keys of the partner, revoked ones included, oldest first."
  @spec list(User.t(), Ecto.UUID.t()) :: {:ok, [ApiKey.t()]} | {:error, not_allowed()}
  def list(user, partner_id) do
    with :ok <- allowed(user, partner_id), do: {:ok, api_key_manager().list(partner_id)}
  end

  @doc "Revokes a key of the partner by public id, recording the user who revokes it."
  @spec revoke(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, ApiKey.t()} | {:error, :not_found | not_allowed()}
  def revoke(user, partner_id, public_id, actor) do
    Audit.record_with(
      :api_key_revoked,
      actor,
      fn -> revoke_key(user, partner_id, public_id) end,
      &entry(&1, %{name: &1.name})
    )
  end

  defp revoke_key(user, partner_id, public_id) do
    with :ok <- allowed(user, partner_id),
         {:ok, public_id} <- PublicId.cast(public_id) do
      api_key_manager().revoke(partner_id, public_id, DateTime.utc_now(), user.public_id)
    end
  end

  @doc """
  Replaces the address ranges of an active key of the partner by public id
  with `allowed_ips`; an empty list allows any address.
  """
  @spec set_allowed_ips(User.t(), Ecto.UUID.t(), term(), term(), Actor.t()) ::
          {:ok, ApiKey.t()}
          | {:error, {:invalid, ApiKey.errors()} | :revoked | :not_found | not_allowed()}
  def set_allowed_ips(user, partner_id, public_id, attrs, actor) do
    Audit.record_with(
      :api_key_allowed_ips_set,
      actor,
      fn -> update_allowed_ips(user, partner_id, public_id, attrs) end,
      &entry(&1, %{name: &1.name, allowed_ips: &1.allowed_ips})
    )
  end

  defp update_allowed_ips(user, partner_id, public_id, attrs) do
    changeset = ApiKey.allowed_ips_changeset(%ApiKey{}, attrs)

    with :ok <- allowed(user, partner_id),
         {:ok, public_id} <- PublicId.cast(public_id),
         {:ok, %ApiKey{allowed_ips: allowed_ips}} <- valid(changeset) do
      api_key_manager().update_allowed_ips(partner_id, public_id, allowed_ips)
    end
  end

  @doc """
  Archives a revoked key of the partner by public id, its deletion for good:
  no list shows it again, while its transactions still name it.
  """
  @spec archive(User.t(), Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, ApiKey.t()} | {:error, :active | :not_found | not_allowed()}
  def archive(user, partner_id, public_id, actor) do
    Audit.record_with(
      :api_key_archived,
      actor,
      fn -> archive_key(user, partner_id, public_id) end,
      &entry(&1, %{name: &1.name})
    )
  end

  defp archive_key(user, partner_id, public_id) do
    with :ok <- allowed(user, partner_id),
         {:ok, public_id} <- PublicId.cast(public_id) do
      api_key_manager().archive(partner_id, public_id, DateTime.utc_now())
    end
  end

  # The audit entry: the key's partner, the key, and the details (D58).
  defp entry(api_key, details), do: {api_key.partner_id, {:api_key, api_key.public_id}, details}

  # A key's ranges are recorded only when it is created limited to them.
  defp created_details(%ApiKey{allowed_ips: []} = api_key), do: %{name: api_key.name}

  defp created_details(api_key),
    do: %{name: api_key.name, allowed_ips: api_key.allowed_ips}

  defp valid(%Ecto.Changeset{valid?: true} = changeset),
    do: {:ok, Ecto.Changeset.apply_changes(changeset)}

  defp valid(changeset), do: {:error, {:invalid, ApiKey.error_codes(changeset)}}

  defp allowed(user, partner_id),
    do: if(User.manages_partner?(user, partner_id), do: :ok, else: {:error, :not_allowed})

  @spec api_key_manager() :: ApiKeyManager.t()
  defp api_key_manager, do: Config.fetch!(LoyaltyEngine.Identity, :api_key_manager)
end
