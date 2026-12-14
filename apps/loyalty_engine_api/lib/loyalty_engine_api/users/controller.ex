defmodule LoyaltyEngineApi.Users.Controller do
  @moduledoc """
  The current user and their personal tokens (D42). Every action runs after
  `LoyaltyEngineApi.Auth`, which assigns `:current_user`.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Identity
  alias LoyaltyEngineApi.Auth
  alias LoyaltyEngineApi.JsonApi.Document
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Users.JSON
  alias LoyaltyEngineApi.Users.OpenApi

  tags(["Users"])

  operation(:show,
    operation_id: "fetchCurrentUser",
    summary: "Fetch the current user",
    description: """
    The signed-in user and their roles, so a client shows the sections they
    allow. With the session cookie, `meta.csrfToken` has the CSRF token.
    """,
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The current user", OpenApi.UserDocument)}] ++
        OpenApiSchema.errors([400, 401, 406])
  )

  operation(:list_tokens,
    operation_id: "listPersonalTokens",
    summary: "List the personal tokens of the current user",
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The personal tokens", OpenApi.TokenCollection)}] ++
        OpenApiSchema.errors([400, 401, 406])
  )

  operation(:create_token,
    operation_id: "createPersonalToken",
    summary: "Create a personal token",
    description: """
    Creates a token for tools, sent as `Authorization: Bearer <token>`. The
    secret is in the answer only; store it then. The token expires after
    `expiresInDays`, from 1 to 30 by default, or after 24 hours by default
    when it is not given; an expired token answers `401`. `GET
    /api/v1/settings` gives the values in force.
    """,
    parameters: [OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body:
      {"A personalTokens document", OpenApiSchema.media_type(), OpenApi.TokenCreation,
       required: true},
    responses:
      [{201, OpenApiSchema.response("The token and its secret", OpenApi.TokenDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 406, 409, 415, 422])
  )

  operation(:revoke_token,
    operation_id: "revokePersonalToken",
    summary: "Revoke a personal token",
    parameters: [
      OpenApiSchema.id_parameter(:id, "Public id of the token"),
      OpenApiSchema.csrf_token_parameter()
    ],
    security: OpenApiSchema.security(),
    responses: [{204, "Revoked"}] ++ OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case Query.none(conn.query_params) do
      :ok ->
        %{current_user: user, session_token: session} = conn.assigns
        csrf = session && Auth.csrf_token(conn, session)
        Response.send_document(conn, 200, JSON.show(user, csrf))

      error ->
        send_error(conn, error)
    end
  end

  @spec list_tokens(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def list_tokens(conn, _params) do
    case Query.none(conn.query_params) do
      :ok ->
        tokens = Identity.list_personal_tokens(conn.assigns.current_user)
        Response.send_document(conn, 200, JSON.tokens(tokens))

      error ->
        send_error(conn, error)
    end
  end

  @spec create_token(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create_token(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "personalTokens"),
         {:ok, %{token: token, secret: secret}} <-
           Identity.create_personal_token(
             conn.assigns.current_user,
             %{name: attributes["name"], expires_in_days: attributes["expiresInDays"]},
             conn.assigns.actor
           ) do
      conn
      |> put_resp_header("location", JSON.token_path(token))
      |> Response.send_document(201, JSON.created_token(token, secret))
    else
      error -> send_error(conn, error)
    end
  end

  @spec revoke_token(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke_token(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, _token} <-
           Identity.revoke_personal_token(conn.assigns.current_user, id, conn.assigns.actor) do
      send_resp(conn, 204, "")
    else
      error -> send_error(conn, error)
    end
  end

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors do
        attribute = attribute(field)
        Error.invalid_attribute(attribute, code, detail(attribute, code))
      end

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp attribute(:expires_in_days), do: "expiresInDays"
  defp attribute(field), do: to_string(field)

  defp detail(attribute, :required), do: "#{attribute} is required"
  defp detail(attribute, :too_long), do: "#{attribute} is longer than 100 characters"

  defp detail(attribute, :out_of_range),
    do: "#{attribute} is not a whole number from 1 to #{Identity.max_personal_token_days()}"
end
