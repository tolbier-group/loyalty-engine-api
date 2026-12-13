defmodule LoyaltyEngineApi.ApiDocs.Controller do
  @moduledoc """
  Serves the API reference: a Scalar page that renders the partner's OpenAPI
  document of `/api/openapi` (D40, D63), or, in development only, the
  internal one of `/dev/api/openapi`. The page mounts it on `#scalar`: the
  Scalar script also mounts itself, without configuration, on any element
  with the id `api-reference`, which would show a second, empty reference.

  Since step 11.20 Scalar loads from its CDN at an exact version, checked
  with Subresource Integrity, and the page's Content Security Policy runs only
  that file and the page's own inline script, by its hash, so a changed or
  injected script cannot act with the visitor's session.
  """

  use LoyaltyEngineApi, :controller

  @scalar_url "https://cdn.jsdelivr.net/npm/@scalar/api-reference@1.88.0/dist/browser/standalone.js"
  @scalar_integrity "sha384-EqxZbpc6fWzLoOtNJjm24j61zNQ6Rx5036TDFn84mI+ScgpUOYBghjuYMGddOviy"

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params), do: reference(conn, "Loyalty Engine Partner API", "/api/openapi")

  @spec internal(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def internal(conn, _params),
    do: reference(conn, "Loyalty Engine API, internal", "/dev/api/openapi")

  # The title and the document's URL are the actions' constants, never the
  # request's input.
  # sobelow_skip ["XSS.HTML"]
  defp reference(conn, title, url) do
    mount = ~s[Scalar.createApiReference("#scalar", {url: "#{url}"})]

    conn
    |> put_resp_header("content-security-policy", content_security_policy(mount))
    |> html(page(title, mount))
  end

  # Scalar injects its styles inline, uses the system's fonts, fetches the
  # document from this origin, and previews responses from data and blob URLs;
  # nothing else may load, and no page may frame the reference.
  defp content_security_policy(mount) do
    Enum.join(
      [
        "default-src 'none'",
        "script-src #{@scalar_url} 'sha256-#{Base.encode64(:crypto.hash(:sha256, mount))}'",
        "style-src 'unsafe-inline'",
        "img-src 'self' data: blob:",
        "connect-src 'self'",
        "base-uri 'none'",
        "form-action 'none'",
        "frame-ancestors 'none'"
      ],
      "; "
    )
  end

  defp page(title, mount) do
    """
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>#{title}</title>
      </head>
      <body>
        <div id="scalar"></div>
        <script src="#{@scalar_url}" integrity="#{@scalar_integrity}" crossorigin="anonymous"></script>
        <script>#{mount}</script>
      </body>
    </html>
    """
  end
end
