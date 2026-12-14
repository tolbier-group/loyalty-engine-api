defmodule LoyaltyEngineApi.ApiKeys.Controller do
  @moduledoc """
  The API keys of the current partner user's partner (D42, D47): list,
  create, limit to address ranges, revoke, and archive, the deletion for good
  of a revoked key. Every action runs after `LoyaltyEngineApi.Auth`, which
  admits a user's session or personal token and not an API key. A user of no
  partner answers `403`.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Identity
  alias LoyaltyEngineApi.ApiKeys.JSON
  alias LoyaltyEngineApi.ApiKeys.OpenApi
  alias LoyaltyEngineApi.JsonApi.Document
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response

  tags(["API keys"])

  operation(:index,
    operation_id: "listApiKeys",
    summary: "List the partner's API keys",
    description:
      "Every key of the partner, revoked ones included, oldest first, without secrets.",
    parameters: [OpenApiSchema.partner_parameter()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The partner's API keys", OpenApi.ApiKeyCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:create,
    operation_id: "createApiKey",
    summary: "Create an API key",
    description: """
    Creates a key for the partner's systems, sent as `Authorization: Bearer
    <key>`, which acts as the partner. The secret is in the answer only; store
    it then. With `allowedIps`, IPv4 or IPv6 ranges in CIDR notation or single
    addresses, at most 20, the key is accepted only from those addresses and
    answers `403` `api_key_address_not_allowed` from any other.
    """,
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body:
      {"An apiKeys document", OpenApiSchema.media_type(), OpenApi.ApiKeyCreation, required: true},
    responses:
      [{201, OpenApiSchema.response("The key and its secret", OpenApi.CreatedApiKeyDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409, 415, 422])
  )

  operation(:update,
    operation_id: "updateApiKey",
    summary: "Limit an API key to address ranges",
    description: """
    Replaces the address ranges, `allowedIps`, an active key is accepted from;
    an empty list accepts it from any address. A revoked key answers `409`
    `api_key_revoked`.
    """,
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the key"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    request_body:
      {"An apiKeys document", OpenApiSchema.media_type(), OpenApi.ApiKeyUpdate, required: true},
    responses:
      [{200, OpenApiSchema.response("The key", OpenApi.ApiKeyDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409, 415, 422])
  )

  operation(:revoke,
    operation_id: "revokeApiKey",
    summary: "Revoke an API key",
    description:
      "A revoked key never authenticates again; it stays in the list with its last use.",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the key"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The revoked key", OpenApi.ApiKeyDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:archive,
    operation_id: "archiveApiKey",
    summary: "Delete a revoked API key for good",
    description: """
    Archives a revoked key: it leaves the list for good, while the transactions
    it moved still name it. A key not yet revoked answers `409`
    `api_key_active`; revoke it first.
    """,
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the key"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    responses: [{204, "Archived"}] ++ OpenApiSchema.errors([400, 401, 403, 404, 406, 409])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, api_keys} <-
           Identity.list_api_keys(conn.assigns.current_user, conn.assigns.partner_id) do
      Response.send_document(conn, 200, JSON.index(api_keys))
    else
      error -> send_error(conn, error)
    end
  end

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "apiKeys"),
         {:ok, %{api_key: api_key, secret: secret}} <-
           Identity.create_api_key(
             conn.assigns.current_user,
             conn.assigns.partner_id,
             Map.put(allowed_ips_attrs(attributes), :name, attributes["name"]),
             conn.assigns.actor
           ) do
      conn
      |> put_resp_header("location", JSON.path(api_key))
      |> Response.send_document(201, JSON.created(api_key, secret))
    else
      error -> send_error(conn, error)
    end
  end

  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update(conn, %{"id" => id} = params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.update_attributes(params, "apiKeys", id),
         {:ok, api_key} <-
           Identity.set_api_key_allowed_ips(
             conn.assigns.current_user,
             conn.assigns.partner_id,
             id,
             allowed_ips_attrs(attributes),
             conn.assigns.actor
           ) do
      Response.send_document(conn, 200, JSON.show(api_key))
    else
      error -> send_error(conn, error)
    end
  end

  @spec revoke(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, api_key} <-
           Identity.revoke_api_key(
             conn.assigns.current_user,
             conn.assigns.partner_id,
             id,
             conn.assigns.actor
           ) do
      Response.send_document(conn, 200, JSON.show(api_key))
    else
      error -> send_error(conn, error)
    end
  end

  @spec archive(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def archive(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, _api_key} <-
           Identity.archive_api_key(
             conn.assigns.current_user,
             conn.assigns.partner_id,
             id,
             conn.assigns.actor
           ) do
      send_resp(conn, 204, "")
    else
      error -> send_error(conn, error)
    end
  end

  # Only a sent `allowedIps`: a new key without it has no ranges, and an
  # update without it is invalid.
  defp allowed_ips_attrs(%{"allowedIps" => allowed_ips}), do: %{allowed_ips: allowed_ips}
  defp allowed_ips_attrs(_attributes), do: %{}

  defp send_error(conn, {:error, :revoked}) do
    error =
      Error.new(409, code: "api_key_revoked", detail: "a revoked key is no longer limited")

    Response.send_errors(conn, 409, [error])
  end

  defp send_error(conn, {:error, :active}) do
    error = Error.new(409, code: "api_key_active", detail: "revoke the key before deleting it")
    Response.send_errors(conn, 409, [error])
  end

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors,
          do: Error.invalid_attribute(attribute(field), code, detail(attribute(field), code))

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, :not_allowed}) do
    error =
      Error.new(403,
        code: "partner_user_required",
        detail: "only a user of the partner, or an operator, manages its API keys"
      )

    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp attribute(:allowed_ips), do: "allowedIps"
  defp attribute(field), do: to_string(field)

  defp detail(attribute, :required), do: "#{attribute} is required"
  defp detail("allowedIps", :too_long), do: "allowedIps has more than 20 ranges"
  defp detail(attribute, :too_long), do: "#{attribute} is longer than 100 characters"

  defp detail("allowedIps", :invalid_format),
    do: "allowedIps must be a list of IPv4 or IPv6 addresses or CIDR ranges"

  defp detail(attribute, :invalid_format), do: "#{attribute} has an invalid format"
end
