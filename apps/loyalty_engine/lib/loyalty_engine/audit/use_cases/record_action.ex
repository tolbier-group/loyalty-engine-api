defmodule LoyaltyEngine.Audit.UseCases.RecordAction do
  @moduledoc """
  Use case that makes a change and appends it to the audit log in one
  database transaction (D57), so the log has an entry for every change and
  for no rejected one.
  """

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.Ports.EntryRecorder
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.Transaction

  @typedoc """
  What the action was done on, by public id, or `:each_time` for an action
  done again and again on the same thing, recorded each time under an id of
  its own.
  """
  @type subject :: {Entry.subject_type(), Ecto.UUID.t() | :each_time}

  @typedoc """
  The partner acted for, or `nil`, the subject, and the details of a change's
  result, or `:unchanged` when the change found nothing to change.
  """
  @type entry_of(result) ::
          (result -> {Ecto.UUID.t() | nil, subject(), Entry.details()} | :unchanged)

  @doc """
  Runs the change in a transaction and, when it succeeds, records the action
  through the `entry_recorder` with the partner, subject, and details that
  `entry_of` takes from its result (D58). A rejected change, or one that
  `entry_of` finds `:unchanged`, records nothing; a rejected one returns its
  error.
  """
  @spec call(Entry.action(), Actor.t(), (-> {:ok, result} | {:error, reason}), entry_of(result)) ::
          {:ok, result} | {:error, reason}
        when result: term(), reason: term()
  def call(action, actor, change, entry_of) do
    Transaction.run(fn ->
      with {:ok, result} <- change.() do
        :ok = record(action, actor, entry_of.(result))
        {:ok, result}
      end
    end)
  end

  defp record(_action, _actor, :unchanged), do: :ok

  defp record(action, actor, {partner_id, subject, details}),
    do: entry_recorder().insert_entry(entry(action, actor, partner_id, subject, details))

  defp entry(action, {actor_type, actor_id, actor_label}, partner_id, subject, details) do
    {subject_type, subject_id} = subject_of(subject)

    %Entry{
      action: action,
      actor_type: actor_type,
      actor_id: actor_id,
      actor_label: actor_label,
      partner_id: partner_id,
      subject_type: subject_type,
      subject_id: subject_id,
      details: details
    }
  end

  # The log records an action once per subject, so an action recorded each
  # time gets a subject id of its own.
  defp subject_of({type, :each_time}), do: {type, Ecto.UUID.generate()}
  defp subject_of(subject), do: subject

  @spec entry_recorder() :: EntryRecorder.t()
  defp entry_recorder, do: Config.fetch!(LoyaltyEngine.Audit, :entry_recorder)
end
