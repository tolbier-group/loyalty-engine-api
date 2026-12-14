defmodule LoyaltyEngine.Webhooks do
  @moduledoc """
  Public facade of the webhooks context (D62), which notifies each partner of
  its movements and of the end of its imports (D68). Each earn, redemption,
  reversal, and completed import records an event in its transaction, and Oban
  delivers it, signed, to the partner's endpoint, retrying until it is
  delivered or its attempts run out. The movements of an import record none.
  Setting the endpoint, rotating its secret, and redelivering an event record
  the actor's change in the audit log (D74).
  """

  use Boundary,
    deps: [
      LoyaltyEngine.Audit,
      LoyaltyEngine.Imports,
      LoyaltyEngine.Infrastructure,
      LoyaltyEngine.Ledger,
      LoyaltyEngine.Members
    ],
    exports: [Endpoint, Event, Attempt, Signature, DeliveryPolicy]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Ledger.Transaction
  alias LoyaltyEngine.Webhooks.DeliveryPolicy
  alias LoyaltyEngine.Webhooks.Endpoint
  alias LoyaltyEngine.Webhooks.Event
  alias LoyaltyEngine.Webhooks.Signature
  alias LoyaltyEngine.Webhooks.UseCases.ManageEndpoint
  alias LoyaltyEngine.Webhooks.UseCases.RecordImport
  alias LoyaltyEngine.Webhooks.UseCases.RecordMovement
  alias LoyaltyEngine.Webhooks.UseCases.ReviewEvents

  @typedoc "The events of a page, their total number, and the page."
  @type event_listing :: ReviewEvents.listing()

  @doc """
  How events are delivered, as partners rely on it (D71): the attempts, the
  wait after each failed one, the time limit of an answer, and the signature's
  tolerance.
  """
  @spec delivery_policy() :: DeliveryPolicy.t()
  defdelegate delivery_policy(), to: DeliveryPolicy, as: :policy

  @doc """
  Records the event of a partner's movement, a transaction with its entries
  loaded, and enqueues its delivery, in the caller's database transaction. A
  partner without an enabled endpoint records nothing, and a movement already
  recorded, such as a retried request's, records nothing new.
  """
  @spec record_movement(Ecto.UUID.t(), Transaction.t()) :: :ok
  defdelegate record_movement(partner_id, transaction), to: RecordMovement, as: :call

  @doc """
  Records the event of a partner's completed import, with its progress, and
  enqueues its delivery, in the caller's database transaction. A partner
  without an enabled endpoint records nothing, and an import already recorded
  records nothing new.
  """
  @spec record_import(Import.t()) :: :ok
  defdelegate record_import(import), to: RecordImport, as: :call

  @doc """
  Creates the endpoint of a partner being registered, at the demo receiver,
  enabled, with a new secret (step 8.7).
  """
  @spec create_endpoint(Ecto.UUID.t()) :: :ok
  defdelegate create_endpoint(partner_id), to: ManageEndpoint, as: :create

  @doc "The partner's endpoint, which every partner has; its secret is not to be shown."
  @spec fetch_endpoint(term()) :: {:ok, Endpoint.t()} | {:error, :partner_not_found}
  defdelegate fetch_endpoint(partner_id), to: ManageEndpoint, as: :fetch

  @doc """
  Updates the partner's endpoint: its URL, an `https` one, and whether it is
  enabled, keeping its secret. `demo_receiver: true` sets the demo
  receiver's URL instead of `url`, failing the percentage of deliveries in
  `demo_failure_rate`, an integer from 0 to 100 (step 8.25). Returns `{:error, :partner_not_found}` for
  an unknown partner, and the error code of each invalid field, as
  `{:invalid, errors}`. Records the actor's `webhook_endpoint_set`.
  """
  @spec put_endpoint(term(), ManageEndpoint.attrs(), Actor.t()) ::
          {:ok, Endpoint.t()} | {:error, :partner_not_found | {:invalid, Endpoint.errors()}}
  defdelegate put_endpoint(partner_id, attrs, actor), to: ManageEndpoint, as: :put

  @doc """
  Gives the partner's endpoint a new secret, to show once, and records the
  actor's `webhook_secret_rotated`.
  """
  @spec rotate_secret(term(), Actor.t()) :: {:ok, Endpoint.t()} | {:error, :partner_not_found}
  defdelegate rotate_secret(partner_id, actor), to: ManageEndpoint

  @doc "The URL of the demo receiver for the partner, its default endpoint (step 8.5)."
  @spec demo_receiver_url(Ecto.UUID.t()) :: String.t()
  defdelegate demo_receiver_url(partner_id), to: ManageEndpoint

  @doc "Whether the endpoint is the demo receiver."
  @spec demo_receiver?(Endpoint.t()) :: boolean()
  defdelegate demo_receiver?(endpoint), to: ManageEndpoint

  @doc "The percentage of deliveries the endpoint's demo receiver fails, 0 for its own URL."
  @spec demo_failure_rate(Endpoint.t()) :: ManageEndpoint.failure_rate()
  defdelegate demo_failure_rate(endpoint), to: ManageEndpoint

  @doc """
  Verifies a delivery as its partner does, with the endpoint's secret: the
  `webhook-*` headers, among any `{name, value}` pairs, and the body, at
  `now` in Unix seconds.
  """
  @spec verify_delivery(String.t(), [{String.t(), String.t()}], binary(), integer()) ::
          :ok | {:error, Signature.verify_error()}
  defdelegate verify_delivery(secret, headers, body, now), to: Signature, as: :verify

  @doc "Lists a page of the partner's events, newest first, as `Page.new/1` validates it."
  @spec list_events(Ecto.UUID.t(), term()) :: {:ok, event_listing()} | {:error, :invalid_page}
  defdelegate list_events(partner_id, page), to: ReviewEvents, as: :list

  @doc "The partner's event of a public id, `evt_…`, with its attempts in order."
  @spec fetch_event(Ecto.UUID.t(), term()) :: {:ok, Event.t()} | {:error, :not_found}
  defdelegate fetch_event(partner_id, public_id), to: ReviewEvents, as: :fetch

  @doc """
  Redelivers the partner's failed event: sets it back to `pending` and
  enqueues a new job for the same event and id, whose attempts continue its
  numbering, and records the actor's `webhook_event_redelivered`. Returns
  `{:error, :not_failed}` for an event that has not failed.
  """
  @spec redeliver_event(Ecto.UUID.t(), term(), Actor.t()) ::
          {:ok, Event.t()} | {:error, :not_found | :not_failed}
  defdelegate redeliver_event(partner_id, public_id, actor), to: ReviewEvents, as: :redeliver
end
