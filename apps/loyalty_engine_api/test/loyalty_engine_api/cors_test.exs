defmodule LoyaltyEngineApi.CorsTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox

  alias LoyaltyEngine.Health.DatabaseCheckerMock

  # The test configuration allows only this fictitious origin.
  @allowed_origin "https://client.test"
  @other_origin "https://other.test"

  setup do
    stub(DatabaseCheckerMock, :check, fn _time_limit_ms -> :ok end)
    :ok
  end

  test "[BE_3_2] gives no CORS permission to an origin that is not configured", %{conn: conn} do
    conn = conn |> put_req_header("origin", @other_origin) |> get(~p"/api/health")

    assert conn.status == 200
    assert get_resp_header(conn, "access-control-allow-origin") == []
  end

  test "[BE_3_2] gives no preflight permission to an origin that is not configured", %{conn: conn} do
    conn = preflight(conn, @other_origin, "GET", "accept")

    assert get_resp_header(conn, "access-control-allow-origin") == []
  end

  test "[BE_3_2] gives no preflight permission for a header that is not allowed", %{conn: conn} do
    conn = preflight(conn, @allowed_origin, "GET", "authorization")

    assert get_resp_header(conn, "access-control-allow-origin") == []
  end

  test "[BE_7_4] allows a configured origin with credentials, for the session cookie",
       %{conn: conn} do
    conn = conn |> put_req_header("origin", @allowed_origin) |> get(~p"/api/health")

    assert conn.status == 200
    assert get_resp_header(conn, "access-control-allow-origin") == [@allowed_origin]
    assert get_resp_header(conn, "access-control-allow-credentials") == ["true"]
    assert get_resp_header(conn, "vary") |> Enum.any?(&(&1 =~ ~r/origin/i))
  end

  test "[BE_7_5] gives no preflight permission for a method that is not allowed", %{conn: conn} do
    conn = preflight(conn, @allowed_origin, "TRACE", "accept")

    assert get_resp_header(conn, "access-control-allow-origin") == []
  end

  test "[BE_11_11] answers a preflight request from a configured origin, with the idempotency key, CSRF, and partner headers, PUT, PATCH, and DELETE, and credentials",
       %{conn: conn} do
    conn =
      preflight(
        conn,
        @allowed_origin,
        "PATCH",
        "accept, content-type, idempotency-key, x-csrf-token, x-partner-id"
      )

    assert conn.status == 200
    assert conn.halted
    assert get_resp_header(conn, "access-control-allow-origin") == [@allowed_origin]

    assert allowed(conn, "access-control-allow-methods") ==
             ["DELETE", "GET", "PATCH", "POST", "PUT"]

    assert allowed(conn, "access-control-allow-headers") ==
             ["accept", "content-type", "idempotency-key", "x-csrf-token", "x-partner-id"]

    assert get_resp_header(conn, "access-control-allow-credentials") == ["true"]
  end

  defp preflight(conn, origin, method, headers) do
    conn
    |> put_req_header("origin", origin)
    |> put_req_header("access-control-request-method", method)
    |> put_req_header("access-control-request-headers", headers)
    |> options(~p"/api/health")
  end

  defp allowed(conn, header) do
    conn
    |> get_resp_header(header)
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.map(&String.trim/1)
    |> Enum.sort()
  end
end
