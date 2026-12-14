defmodule LoyaltyEngine.Imports.Import do
  @moduledoc """
  A file of a partner's customers and operations (D68), uploaded by a user or
  an API key, whose email or name it keeps as it was then. It is `processing` until none of its rows is pending, and then
  `completed`. It keeps its progress: how many rows are applied and how many
  failed, which `RowQueue` counts as they settle.
  """

  use Ecto.Schema

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Imports.Row

  @type status :: :processing | :completed

  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          public_id: Ecto.UUID.t() | nil,
          partner_id: Ecto.UUID.t() | nil,
          status: status(),
          total_rows: pos_integer() | nil,
          applied_rows: non_neg_integer(),
          failed_rows: non_neg_integer(),
          acted_by_user_id: Ecto.UUID.t() | nil,
          acted_by_api_key_id: Ecto.UUID.t() | nil,
          actor_label: String.t() | nil,
          rows: [Row.t()] | Ecto.Association.NotLoaded.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @schema_prefix "imports"
  schema "imports" do
    field :public_id, Ecto.UUID, autogenerate: true
    field :partner_id, Ecto.UUID
    field :status, Ecto.Enum, values: [:processing, :completed], default: :processing
    field :total_rows, :integer
    field :applied_rows, :integer, default: 0
    field :failed_rows, :integer, default: 0
    field :acted_by_user_id, Ecto.UUID
    field :acted_by_api_key_id, Ecto.UUID
    field :actor_label, :string

    has_many :rows, Row

    timestamps(type: :utc_datetime_usec)
  end

  @doc "A partner's import of a number of rows, uploaded by the actor."
  @spec new(Ecto.UUID.t(), Actor.identified(), pos_integer()) :: t()
  def new(partner_id, actor, total_rows),
    do: put_actor(%__MODULE__{partner_id: partner_id, total_rows: total_rows}, actor)

  @doc "How many rows of the import have a status."
  @spec count_rows(t(), Row.status()) :: non_neg_integer()
  def count_rows(%__MODULE__{applied_rows: applied}, :applied), do: applied
  def count_rows(%__MODULE__{failed_rows: failed}, :failed), do: failed

  def count_rows(%__MODULE__{} = import, :pending),
    do: import.total_rows - import.applied_rows - import.failed_rows

  @doc "Who uploaded the import, with their email or name as it was then."
  @spec actor(t()) :: Actor.identified()
  def actor(%__MODULE__{acted_by_user_id: nil, acted_by_api_key_id: id, actor_label: label}),
    do: {:api_key, id, label}

  def actor(%__MODULE__{acted_by_user_id: id, actor_label: label}), do: {:user, id, label}

  defp put_actor(import, {:user, id, label}),
    do: %{import | acted_by_user_id: id, actor_label: label}

  defp put_actor(import, {:api_key, id, label}),
    do: %{import | acted_by_api_key_id: id, actor_label: label}
end
