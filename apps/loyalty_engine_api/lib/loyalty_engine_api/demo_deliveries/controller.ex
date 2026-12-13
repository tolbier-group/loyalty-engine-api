defmodule LoyaltyEngineApi.DemoDeliveries.Controller do
  @moduledoc """
  The deliveries the demo receiver took for the current partner (step 8.8),
  so its users, API keys, and operators acting for it see its webhooks
  arrive. Only the partner reads them: their payloads name its members.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngineApi.DemoDeliveries.JSON
  alias LoyaltyEngineApi.DemoDeliveries.OpenApi
  alias LoyaltyEngineApi.DemoReceiver.Inbox
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response

  tags(["Webhooks"])

  operation(:index,
    operation_id: "listDemoDeliveries",
    summary: "List what the demo receiver received for the partner",
    description: """
    The last deliveries of the partner's events that the demo receiver took,
    newest first: the status each one answered, and its payload. It keeps
    only deliveries whose signature verifies, so a forged one never appears,
    and keeps them in memory only.
    """,
    parameters: [OpenApiSchema.partner_parameter()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The deliveries, newest first", OpenApi.DeliveryList)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case Query.none(conn.query_params) do
      :ok ->
        Response.send_document(conn, 200, JSON.index(Inbox.list(conn.assigns.partner_id)))

      {:error, reason} ->
        Response.send_common_error(conn, reason)
    end
  end
end
