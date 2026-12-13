defmodule LoyaltyEngineApi.WebhookEndpoint.Controller do
  @moduledoc """
  The webhook endpoint of the current partner (D62): show, set, and rotate
  its secret. Only the partner's own users and operators acting for it reach
  it, after `LoyaltyEngineApi.Auth`, which admits no API key: a key that
  leaked could otherwise send the partner's events elsewhere.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngineApi.AuditTrail
  alias LoyaltyEngineApi.JsonApi.Document
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.WebhookEndpoint.JSON
  alias LoyaltyEngineApi.WebhookEndpoint.OpenApi

  tags(["Webhooks"])

  operation(:show,
    operation_id: "getWebhookEndpoint",
    summary: "Show the partner's webhook endpoint",
    description: """
    Its URL, whether it is enabled, and whether it is the demo receiver,
    without its secret. A partner without an endpoint gets one at the demo
    receiver the first time.
    """,
    parameters: [OpenApiSchema.partner_parameter()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The endpoint", OpenApi.EndpointDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:put,
    operation_id: "putWebhookEndpoint",
    summary: "Set the partner's webhook endpoint",
    description: """
    Updates the endpoint every partner has from its registration: its URL, an
    `https` one that receives the partner's events signed with Standard
    Webhooks, and whether it is enabled, keeping its secret, which only a
    rotation shows. `demoReceiver: true` points it at the demo receiver
    instead of a `url`, and `demoFailureRate`, from 0 to 100, makes it fail
    that percentage of the deliveries at random, to try the retries.
    """,
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body:
      {"A webhookEndpoints document", OpenApiSchema.media_type(), OpenApi.EndpointRequest,
       required: true},
    responses:
      [{200, OpenApiSchema.response("The updated endpoint", OpenApi.EndpointDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409, 415, 422])
  )

  operation(:rotate_secret,
    operation_id: "rotateWebhookSecret",
    summary: "Rotate the webhook endpoint's secret",
    description: "Replaces the secret; the new one is in this answer only.",
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The endpoint and its new secret", OpenApi.SecretDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    with :ok <- Query.none(conn.query_params),
         :ok <- allowed(conn),
         {:ok, endpoint} <- Webhooks.fetch_endpoint(conn.assigns.partner_id) do
      Response.send_document(conn, 200, JSON.show(endpoint))
    else
      error -> send_error(conn, error)
    end
  end

  @spec put(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def put(conn, params) do
    with :ok <- Query.none(conn.query_params),
         :ok <- allowed(conn),
         {:ok, attributes} <- Document.attributes(params, "webhookEndpoints"),
         {:ok, endpoint} <-
           AuditTrail.record_with(
             conn,
             :webhook_endpoint_set,
             fn -> put_endpoint(conn.assigns.partner_id, attributes) end,
             fn endpoint ->
               {change(:webhook_endpoint), %{url: endpoint.url, enabled: endpoint.enabled}}
             end
           ) do
      Response.send_document(conn, 200, JSON.show(endpoint))
    else
      error -> send_error(conn, error)
    end
  end

  @spec rotate_secret(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rotate_secret(conn, _params) do
    with :ok <- Query.none(conn.query_params),
         :ok <- allowed(conn),
         {:ok, endpoint} <-
           AuditTrail.record_with(
             conn,
             :webhook_secret_rotated,
             fn -> Webhooks.rotate_secret(conn.assigns.partner_id) end,
             fn endpoint -> {change(:webhook_endpoint), %{url: endpoint.url}} end
           ) do
      Response.send_document(conn, 200, JSON.with_secret(endpoint))
    else
      error -> send_error(conn, error)
    end
  end

  defp allowed(conn) do
    if Identity.manages_partner?(conn.assigns.current_user, conn.assigns.partner_id),
      do: :ok,
      else: {:error, :not_allowed}
  end

  defp put_endpoint(partner_id, attributes) do
    attrs =
      for {key, value} <- attributes,
          key in ["url", "enabled", "demoReceiver", "demoFailureRate"],
          into: %{},
          do: {attribute(key), value}

    Webhooks.put_endpoint(partner_id, attrs)
  end

  defp attribute("url"), do: :url
  defp attribute("enabled"), do: :enabled
  defp attribute("demoReceiver"), do: :demo_receiver
  defp attribute("demoFailureRate"), do: :demo_failure_rate

  # A partner changes its one endpoint again and again, each time recorded.
  defp change(type), do: {type, :each_time}

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors,
          do: Error.invalid_attribute(member(field), code, detail(field, code))

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, :not_allowed}) do
    error =
      Error.new(403,
        code: "partner_user_required",
        detail: "only a user of the partner, or an operator, manages its webhook endpoint"
      )

    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, {:error, :partner_not_found}),
    do: Response.send_common_error(conn, :not_found)

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp member(:demo_failure_rate), do: "demoFailureRate"
  defp member(field), do: to_string(field)

  defp detail(field, :required), do: "#{field} is required"
  defp detail(field, :too_long), do: "#{field} is longer than 2048 characters"
  defp detail(:url, :invalid_format), do: "url must be an https URL of a public address"

  defp detail(:demo_failure_rate, :invalid_format),
    do: "demoFailureRate must be an integer from 0 to 100"

  defp detail(field, :invalid_format), do: "#{field} has an invalid format"
end
