defmodule LoyaltyEngineApi.PartnerUsers.Controller do
  @moduledoc """
  The users of the current partner (D59): a user of the partner, or an
  operator who acts for it (D52), lists them, and invites a colleague, who is
  registered as a user of the partner and emailed an invitation to sign in. It runs after
  `LoyaltyEngineApi.Auth`, which admits a user's session or personal token
  and not an API key. A user of no partner, or of another, answers `403`.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Partners
  alias LoyaltyEngineApi.JsonApi.Document
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Users.JSON
  alias LoyaltyEngineApi.Users.OpenApi

  tags(["Users"])

  operation(:index,
    operation_id: "listPartnerUsers",
    summary: "List the partner's users",
    description: "Every user of the partner, oldest first, with their email and roles.",
    parameters: [OpenApiSchema.partner_parameter()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The partner's users", OpenApi.PartnerUserCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:create,
    operation_id: "inviteUser",
    summary: "Invite a colleague to the partner",
    description: """
    Registers a user of the partner with the email, who is emailed a link to
    sign in, and records the invitation in the audit log.
    """,
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body:
      {"A users document", OpenApiSchema.media_type(), OpenApi.UserInvitation, required: true},
    responses:
      [{201, OpenApiSchema.response("The invited user", OpenApi.InvitedUserDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409, 415, 422])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, users} <-
           Identity.list_partner_users(conn.assigns.current_user, conn.assigns.partner_id) do
      Response.send_document(conn, 200, JSON.partner_users(users))
    else
      error -> send_error(conn, error)
    end
  end

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "users"),
         {:ok, user} <-
           Partners.invite_user(
             conn.assigns.current_user,
             conn.assigns.partner_id,
             %{email: attributes["email"]},
             conn.assigns.actor
           ) do
      Response.send_document(conn, 201, JSON.invited(user))
    else
      error -> send_error(conn, error)
    end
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
    error =
      Error.new(403,
        code: "partner_user_required",
        detail: "only a user of the partner, or an operator, manages its users"
      )

    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, {:error, :partner_not_found}),
    do: Response.send_common_error(conn, :not_found)

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp detail(field, :required), do: "#{field} is required"
  defp detail(field, :invalid_format), do: "#{field} has an invalid format"
end
