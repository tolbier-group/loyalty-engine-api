defmodule LoyaltyEngineApi.AuditTrail do
  @moduledoc """
  Makes a controller's change and records it in the audit log (D57), in one
  transaction: who did it, the request's actor as `LoyaltyEngineApi.Auth`
  assigns it, for which partner, on which subject, and with which
  details as they were then (D58).
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngineApi.JsonApi.ResourceId

  @typedoc "What was done, as `Audit` names it."
  @type action :: atom()

  @typedoc "What it was done on: a type and a public id, or `:each_time`, as `Audit` takes it."
  @type subject :: {atom(), ResourceId.t() | :each_time}

  @typedoc "What the action changed, such as a movement's member, amount, and program."
  @type details :: %{atom() => term()}

  @doc """
  Runs `change` and, when it returns `{:ok, result}`, records the action on
  the subject, with the details, that `describe` takes from the result, for
  the partner that `PartnerScope` chose. Only the `Webhooks` and `Imports`
  controllers still record here; every other change is recorded by its use
  case (D57).
  """
  @spec record_with(
          Plug.Conn.t(),
          action(),
          (-> {:ok, result} | {:error, reason}),
          (result -> {subject(), details()})
        ) :: {:ok, result} | {:error, reason}
        when result: term(), reason: term()
  def record_with(conn, action, change, describe) do
    Audit.record_with(action, conn.assigns.actor, change, fn result ->
      {subject, details} = describe.(result)
      {conn.assigns.partner_id, subject, details}
    end)
  end
end
