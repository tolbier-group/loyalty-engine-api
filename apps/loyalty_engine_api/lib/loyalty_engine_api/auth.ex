defmodule LoyaltyEngineApi.Auth do
  @moduledoc """
  Authenticates a request by a bearer token in `Authorization: Bearer` or by
  the session cookie (D42). A personal token or the cookie assigns
  `:current_user`. With `api_keys: true`, a partner's API key, recognized by
  its `le_live_` prefix, assigns `:current_api_key` (D47). Either also
  assigns `:actor`, who acts, as the facades take it and the audit log
  records it: the user with their email or the key with its name (D57);
  elsewhere a key
  answers `403`, since keys only act for their partner's systems: they do
  not manage keys or users nor reach the operator's views. A key limited to
  address ranges also answers `403` from any address but theirs, the client's
  as `LoyaltyEngineApi.ClientAddress` gives it. A bearer token is
  never ignored: when it is invalid, the cookie is not tried.

  Since step 7.9 every route that uses it requires credentials, and a request
  without them answers `401` with `WWW-Authenticate: Bearer`.

  A request authenticated by the cookie that changes state must send the CSRF
  token of its session in `X-CSRF-Token`, on top of `SameSite=Lax` and the
  allowed CORS origins, because other subdomains of the site also get the
  cookie. The CSRF token is an HMAC of the session token with the endpoint's
  secret, so it needs no storage. A bearer token needs none, since browsers
  never send it by themselves.
  """

  @behaviour Plug

  import Plug.Conn

  alias LoyaltyEngine.Identity
  alias LoyaltyEngineApi.ClientAddress
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.Response

  @cookie "le_session"
  @safe_methods ~w(GET HEAD OPTIONS)

  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(conn, opts) do
    conn = conn |> fetch_cookies() |> put_resp_header("cache-control", "no-store")

    case credential(conn) do
      {:api_key, secret} -> authenticate_api_key(conn, secret, opts[:api_keys])
      {:personal, secret} -> authenticate(conn, :personal, secret)
      {:session, secret} -> conn |> authenticate(:session, secret) |> check_csrf(secret)
      :none -> unauthenticated(conn)
    end
  end

  @doc "The CSRF token of a session token."
  @spec csrf_token(Plug.Conn.t(), String.t()) :: String.t()
  def csrf_token(conn, session_token) do
    :hmac
    |> :crypto.mac(:sha256, conn.secret_key_base, "csrf:" <> session_token)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Sets the session cookie: `HttpOnly`, `Secure`, `SameSite=Lax`, for the API's
  host only, and lasting as long as the session.
  """
  @spec put_session_cookie(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def put_session_cookie(conn, session_token) do
    put_resp_cookie(conn, @cookie, session_token,
      http_only: true,
      secure: true,
      same_site: "Lax",
      max_age: Identity.session_validity_s()
    )
  end

  @doc "Deletes the session cookie."
  @spec delete_session_cookie(Plug.Conn.t()) :: Plug.Conn.t()
  def delete_session_cookie(conn),
    do: delete_resp_cookie(conn, @cookie, http_only: true, secure: true, same_site: "Lax")

  defp credential(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> secret] -> bearer(String.trim(secret))
      [_other | _rest] -> {:personal, nil}
      [] -> if secret = conn.req_cookies[@cookie], do: {:session, secret}, else: :none
    end
  end

  defp bearer(secret),
    do: if(Identity.api_key?(secret), do: {:api_key, secret}, else: {:personal, secret})

  defp authenticate_api_key(conn, secret, true) do
    case Identity.authenticate_api_key(secret, ClientAddress.ip(conn)) do
      {:ok, api_key} ->
        conn
        |> assign(:current_api_key, api_key)
        |> assign(:actor, {:api_key, api_key.public_id, api_key.name})

      {:error, :unauthenticated} ->
        unauthenticated(conn)

      {:error, :address_not_allowed} ->
        address_not_allowed(conn)
    end
  end

  defp authenticate_api_key(conn, _secret, _api_keys) do
    error =
      Error.new(403,
        code: "api_key_not_allowed",
        detail: "an API key only acts for its partner's systems; send a user's credentials"
      )

    conn |> Response.send_errors(403, [error]) |> halt()
  end

  defp address_not_allowed(conn) do
    error =
      Error.new(403,
        code: "api_key_address_not_allowed",
        detail: "this API key is not allowed from the client's address"
      )

    conn |> Response.send_errors(403, [error]) |> halt()
  end

  defp authenticate(conn, kind, secret) do
    case Identity.authenticate(kind, secret) do
      {:ok, user} ->
        conn
        |> assign(:current_user, user)
        |> assign(:actor, {:user, user.public_id, user.email})
        |> assign(:session_token, if(kind == :session, do: secret))

      {:error, :unauthenticated} ->
        unauthenticated(conn)
    end
  end

  defp check_csrf(%Plug.Conn{halted: true} = conn, _secret), do: conn

  defp check_csrf(%Plug.Conn{method: method} = conn, _secret) when method in @safe_methods,
    do: conn

  defp check_csrf(conn, secret) do
    case get_req_header(conn, "x-csrf-token") do
      [token] ->
        if Plug.Crypto.secure_compare(token, csrf_token(conn, secret)),
          do: conn,
          else: forbidden(conn)

      _missing ->
        forbidden(conn)
    end
  end

  defp unauthenticated(conn) do
    error =
      Error.new(401,
        code: "unauthenticated",
        detail: "send a session cookie, or a personal token or API key in Authorization: Bearer"
      )

    conn
    |> put_resp_header("www-authenticate", "Bearer")
    |> Response.send_errors(401, [error])
    |> halt()
  end

  defp forbidden(conn) do
    error =
      Error.new(403,
        code: "invalid_csrf_token",
        detail: "a request with the session cookie needs its CSRF token",
        header: "X-CSRF-Token"
      )

    conn |> Response.send_errors(403, [error]) |> halt()
  end
end
