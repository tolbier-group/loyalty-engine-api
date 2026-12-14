defmodule LoyaltyEngineApi.Sessions.Controller do
  @moduledoc """
  Sign-in endpoints (D42): a request for an emailed link, which answers the
  same whether the email belongs to a user or not and is rate limited by
  `Sessions.Throttle`; the exchange of the link's token for a session cookie;
  and signing out.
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
  alias LoyaltyEngineApi.Sessions.Throttle
  alias LoyaltyEngineApi.Users
  alias LoyaltyEngineApi.Users.OpenApi

  @accepted "If the email belongs to a user, a sign-in link was sent to it."

  tags(["Sign-in"])

  operation(:request_link,
    operation_id: "requestSignInLink",
    summary: "Request a sign-in link",
    description: """
    Emails a link to the web client's sign-in page, with a token valid once
    for a configured time, 15 minutes by default. The answer is the same
    whether the email belongs to a user or not. The requests for an email and
    from an address are limited, by default to 5 and 20 an hour; `429` says in
    `Retry-After` how many seconds to wait.
    """,
    request_body:
      {"A signInLinks document", OpenApiSchema.media_type(), OpenApi.SignInLinkRequest,
       required: true},
    responses:
      [{202, OpenApiSchema.response("The request was accepted", OpenApi.SignInLinkAccepted)}] ++
        OpenApiSchema.errors([400, 406, 409, 415, 422, 429])
  )

  operation(:create,
    operation_id: "signIn",
    summary: "Sign in with the token of a link",
    description: """
    Exchanges the token of an emailed link for a session, of 60 days unless
    configured otherwise, sent in the `HttpOnly` cookie `le_session`. The document has the user and the CSRF
    token that requests changing state with the cookie send in `X-CSRF-Token`.
    """,
    request_body:
      {"A sessions document", OpenApiSchema.media_type(), OpenApi.SessionCreation, required: true},
    responses:
      [{201, OpenApiSchema.response("The signed-in user", OpenApi.UserDocument)}] ++
        OpenApiSchema.errors([400, 401, 406, 409, 415])
  )

  operation(:delete,
    operation_id: "signOut",
    summary: "Sign out",
    description: "Ends the session of the cookie and deletes the cookie.",
    parameters: [OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    responses: [{204, "Signed out"}] ++ OpenApiSchema.errors([401, 403, 406])
  )

  @spec request_link(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def request_link(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "signInLinks"),
         :ok <- Throttle.check(conn, attributes["email"]),
         :ok <- Identity.request_sign_in_link(attributes["email"]) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> Response.send_document(202, %{meta: %{message: @accepted}})
    else
      error -> send_error(conn, error)
    end
  end

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attributes} <- Document.attributes(params, "sessions"),
         {:ok, %{user: user, session_token: session}} <-
           Identity.sign_in(attributes["token"]) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> Auth.put_session_cookie(session)
      |> Response.send_document(201, Users.JSON.show(user, Auth.csrf_token(conn, session)))
    else
      error -> send_error(conn, error)
    end
  end

  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, _params) do
    if session = conn.assigns.session_token, do: Identity.sign_out(session)

    conn
    |> Auth.delete_session_cookie()
    |> send_resp(204, "")
  end

  defp send_error(conn, {:error, {:too_many_requests, retry_after_s}}) do
    detail = "too many sign-in links were requested; try again later"
    Throttle.send_too_many_requests(conn, retry_after_s, detail)
  end

  defp send_error(conn, {:error, {:invalid, %{email: :required}}}),
    do:
      Response.send_errors(conn, 422, [
        Error.invalid_attribute("email", :required, "email is required")
      ])

  defp send_error(conn, {:error, :invalid_link}) do
    error =
      Error.new(401,
        code: "invalid_sign_in_link",
        detail: "the link is invalid, expired, or already used; request another one"
      )

    Response.send_errors(conn, 401, [error])
  end

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)
end
