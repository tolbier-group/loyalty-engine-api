defmodule LoyaltyEngineApi.Programs.Controller do
  @moduledoc """
  Programs endpoint: the paginated programs of the caller's partner (D18,
  D45), so clients choose a currency instead of typing it.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Ledger
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Programs.JSON
  alias LoyaltyEngineApi.Programs.OpenApi

  tags(["Programs"])

  operation(:index,
    operation_id: "listPrograms",
    summary: "List the partner's programs",
    description:
      "The programs of the partner of the API key or the partner user, or of the partner " <>
        "an operator names in X-Partner-Id.",
    parameters: [OpenApiSchema.partner_parameter() | OpenApiSchema.page_parameters()],
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response("A page of the partner's programs", OpenApi.ProgramCollection)}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Ledger.list_programs(conn.assigns.partner_id, page) do
      Response.send_document(conn, 200, JSON.index(listing))
    else
      {:error, reason} -> Response.send_common_error(conn, reason)
    end
  end
end
