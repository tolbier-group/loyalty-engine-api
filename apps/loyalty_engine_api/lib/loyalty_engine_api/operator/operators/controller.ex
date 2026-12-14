defmodule LoyaltyEngineApi.Operator.Operators.Controller do
  @moduledoc """
  The operators of the platform (D64): an operator lists them, invites one by
  email, who is emailed a link to sign in, and revokes another, whose
  sessions and tokens stop working at once. Revoking oneself answers `409`.
  Each invitation and revocation is recorded in the audit log, each time it
  happens, since an operator can be revoked and invited again.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Identity
  alias LoyaltyEngineApi.JsonApi.Document
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Operator.OpenApi
  alias LoyaltyEngineApi.Operator.Operators.JSON
  alias LoyaltyEngineApi.Users.OpenApi.UserInvitation

  tags(["Operator"])

  operation(:index,
    operation_id: "listOperators",
    summary: "List the operators",
    description:
      "Every operator, oldest first, with their status: `invited` until they first sign " <>
        "in, then `active`. Operators only.",
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The operators", OpenApi.OperatorCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 406])
  )

  operation(:create,
    operation_id: "inviteOperator",
    summary: "Invite an operator",
    description: """
    Makes the user with the email an operator, registering them, or giving the
    role back to a revoked operator, and emails them a link to sign in, valid
    for a configured time, 7 days by default. An email of a partner user or an operator answers `422`
    `taken`. Recorded in the audit log. Operators only.
    """,
    parameters: [OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body:
      {"A users document", OpenApiSchema.media_type(), UserInvitation, required: true},
    responses:
      [{201, OpenApiSchema.response("The invited operator", OpenApi.OperatorDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 406, 415, 422])
  )

  operation(:delete,
    operation_id: "revokeOperator",
    summary: "Revoke an operator",
    description: """
    Takes the operator role from another operator and ends every session and
    token of theirs. Revoking oneself answers `409` `operator_self_revocation`,
    so the platform always keeps an operator. Recorded in the audit log.
    Operators only.
    """,
    parameters: [
      OpenApiSchema.id_parameter(:id, "The operator's public id"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    responses: [{204, "Revoked"}] ++ OpenApiSchema.errors([400, 401, 403, 404, 406, 409])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, operators} <- Identity.list_operators(conn.assigns.current_user) do
      Response.send_document(conn, 200, JSON.index(operators))
    else
      error -> send_error(conn, error)
    end
  end

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "users"),
         {:ok, operator} <-
           Identity.invite_operator(
             conn.assigns.current_user,
             %{email: attributes["email"]},
             conn.assigns.actor
           ) do
      Response.send_document(conn, 201, JSON.show(operator))
    else
      error -> send_error(conn, error)
    end
  end

  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, _operator} <-
           Identity.revoke_operator(conn.assigns.current_user, id, conn.assigns.actor) do
      send_resp(conn, 204, "")
    else
      error -> send_error(conn, error)
    end
  end

  defp send_error(conn, {:error, :self}) do
    error =
      Error.new(409,
        code: "operator_self_revocation",
        detail: "an operator cannot revoke themselves"
      )

    Response.send_errors(conn, 409, [error])
  end

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors,
          do: Error.invalid_attribute(to_string(field), code, detail(field, code))

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, :email_taken}) do
    error = Error.invalid_attribute("email", "taken", "email is already used")
    Response.send_errors(conn, 422, [error])
  end

  defp send_error(conn, {:error, :not_allowed}) do
    error = Error.new(403, code: "operator_required", detail: "only operators manage operators")
    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp detail(field, :required), do: "#{field} is required"
  defp detail(field, :invalid_format), do: "#{field} has an invalid format"
end
