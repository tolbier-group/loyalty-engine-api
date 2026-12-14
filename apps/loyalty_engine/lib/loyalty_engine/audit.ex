defmodule LoyaltyEngine.Audit do
  @moduledoc """
  Public facade of the audit context (D57), which keeps an append-only log of
  who did what, for which partner, and when. Each use case that changes
  state records its action together with the change (D74), and operators
  read the log.
  """

  use Boundary, deps: [LoyaltyEngine.Infrastructure], exports: [Actor, Entry]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Audit.UseCases.ListEntries
  alias LoyaltyEngine.Audit.UseCases.RecordAction

  @doc """
  Makes a change and records it in one transaction: when `change` returns
  `{:ok, result}`, it records that the actor, a user, an API key, or the
  system (`Actor`), did the action for the partner and on the subject,
  `{type, public_id}`, with the details, that `entry_of` takes from the
  result (D58). The use case runs whole as the change, its checks too
  (D57). A rejected change records nothing, nor one that `entry_of` finds
  `:unchanged`, such as a name set to the one it had. The same action on the
  same subject for the same partner is recorded once; a subject
  `{type, :each_time}` records it each time, under an id of its own.
  """
  @spec record_with(
          Entry.action(),
          Actor.t(),
          (-> {:ok, result} | {:error, reason}),
          RecordAction.entry_of(result)
        ) :: {:ok, result} | {:error, reason}
        when result: term(), reason: term()
  defdelegate record_with(action, actor, change, entry_of), to: RecordAction, as: :call

  @doc """
  Lists the log newest first, one page at a time, for the operator. The page
  has optional `:number` and `:size` values (D18), and the filter an
  optional `:partner_id`. Returns `{:error, :invalid_page}` for an invalid
  page.
  """
  @spec list_entries(term(), ListEntries.filter()) ::
          {:ok, ListEntries.listing()} | {:error, :invalid_page}
  defdelegate list_entries(page_attrs, filter), to: ListEntries, as: :call
end
