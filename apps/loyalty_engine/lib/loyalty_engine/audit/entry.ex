defmodule LoyaltyEngine.Audit.Entry do
  @moduledoc """
  An entry of the audit log (D57): an action, who did it, for which partner,
  on which subject, and when. The actor is a user or an API key, with a
  label, its email or name, as it was then, or a system actor that
  `Audit.Actor` declares, by its fixed id and name, and the details name what the
  action changed, such as a movement's member, amount, and program (D58). The partner is `nil` for an
  action of a user of no partner, such as an operator's personal token.
  Entries are never changed or deleted.
  """

  use Ecto.Schema

  @actions [
    :member_enrolled,
    :member_renamed,
    :points_earned,
    :points_redeemed,
    :transaction_reversed,
    :partner_onboarded,
    :api_key_created,
    :api_key_revoked,
    :api_key_archived,
    :api_key_allowed_ips_set,
    :operator_invited,
    :operator_revoked,
    :signed_in_with_demo_link,
    :personal_token_created,
    :personal_token_revoked,
    :user_invited,
    :webhook_endpoint_set,
    :webhook_secret_rotated,
    :webhook_event_redelivered,
    :import_created
  ]

  @typedoc "What was done."
  @type action ::
          :member_enrolled
          | :member_renamed
          | :points_earned
          | :points_redeemed
          | :transaction_reversed
          | :partner_onboarded
          | :api_key_created
          | :api_key_revoked
          | :api_key_archived
          | :api_key_allowed_ips_set
          | :operator_invited
          | :operator_revoked
          | :signed_in_with_demo_link
          | :personal_token_created
          | :personal_token_revoked
          | :user_invited
          | :webhook_endpoint_set
          | :webhook_secret_rotated
          | :webhook_event_redelivered
          | :import_created

  @typedoc "Who did it."
  @type actor_type :: :user | :api_key | :system

  @typedoc "What it was done on."
  @type subject_type ::
          :member
          | :transaction
          | :partner
          | :api_key
          | :personal_token
          | :user
          | :webhook_endpoint
          | :webhook_event
          | :import

  @typedoc "What the action changed, as it was then; string keys once read back."
  @type details :: %{optional(atom() | String.t()) => term()}

  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          public_id: Ecto.UUID.t() | nil,
          action: action() | nil,
          actor_type: actor_type() | nil,
          actor_id: Ecto.UUID.t() | nil,
          actor_label: String.t() | nil,
          partner_id: Ecto.UUID.t() | nil,
          subject_type: subject_type() | nil,
          subject_id: Ecto.UUID.t() | nil,
          details: details(),
          inserted_at: DateTime.t() | nil
        }

  @schema_prefix "audit"
  schema "entries" do
    field :public_id, Ecto.UUID, autogenerate: true
    field :action, Ecto.Enum, values: @actions
    field :actor_type, Ecto.Enum, values: [:user, :api_key, :system]
    field :actor_id, Ecto.UUID
    field :actor_label, :string
    field :partner_id, Ecto.UUID

    field :subject_type, Ecto.Enum,
      values: [
        :member,
        :transaction,
        :partner,
        :api_key,
        :personal_token,
        :user,
        :webhook_endpoint,
        :webhook_event,
        :import
      ]

    field :subject_id, Ecto.UUID
    field :details, :map, default: %{}

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
