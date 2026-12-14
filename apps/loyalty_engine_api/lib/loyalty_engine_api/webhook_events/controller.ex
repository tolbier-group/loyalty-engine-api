defmodule LoyaltyEngineApi.WebhookEvents.Controller do
  @moduledoc """
  The current partner's webhook events (D62): list them, show one with its
  attempts, and redeliver a failed one. A partner's systems reach them with
  an API key too, to see why a delivery failed and redeliver it.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.WebhookEvents.JSON
  alias LoyaltyEngineApi.WebhookEvents.OpenApi

  tags(["Webhooks"])

  operation(:index,
    operation_id: "listWebhookEvents",
    summary: "List the partner's webhook events",
    description: "A page of the events, newest first, with their delivery status.",
    parameters: [OpenApiSchema.partner_parameter() | OpenApiSchema.page_parameters()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("A page of events, newest first", OpenApi.EventCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:show,
    operation_id: "getWebhookEvent",
    summary: "Show a webhook event with its attempts",
    description:
      "The event, the payload every attempt sends, and each attempt with its answer or error.",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the event, `evt_…`")
    ],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The event and its attempts", OpenApi.DetailedEventDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:redeliver,
    operation_id: "redeliverWebhookEvent",
    summary: "Redeliver a failed webhook event",
    description: """
    Enqueues a new delivery of a failed event, with the same id, so a partner
    that already processed it drops it; its attempts continue its numbering.
    An event that has not failed answers `409`.
    """,
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the event, `evt_…`"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    responses:
      [{202, OpenApiSchema.response("The event, pending again", OpenApi.EventDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Webhooks.list_events(conn.assigns.partner_id, page) do
      Response.send_document(conn, 200, JSON.index(listing))
    else
      error -> send_error(conn, error)
    end
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, event} <- Webhooks.fetch_event(conn.assigns.partner_id, id) do
      Response.send_document(conn, 200, JSON.show(event))
    else
      error -> send_error(conn, error)
    end
  end

  @spec redeliver(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def redeliver(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, event} <-
           Webhooks.redeliver_event(conn.assigns.partner_id, id, conn.assigns.actor) do
      Response.send_document(conn, 202, JSON.summary(event))
    else
      error -> send_error(conn, error)
    end
  end

  defp send_error(conn, {:error, :not_failed}) do
    error =
      Error.new(409, code: "not_failed", detail: "only a failed event is redelivered")

    Response.send_errors(conn, 409, [error])
  end

  defp send_error(conn, {:error, reason})
       when reason in [:bad_request, :invalid_page, :not_found],
       do: Response.send_common_error(conn, reason)
end
