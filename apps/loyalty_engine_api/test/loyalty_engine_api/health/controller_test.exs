defmodule LoyaltyEngineApi.Health.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox

  alias LoyaltyEngine.Health.Adapters.Ecto.DatabaseProbe
  alias LoyaltyEngine.Health.DatabaseCheckerMock

  setup :verify_on_exit!

  test "[BE_3_1] GET /api/health returns 200 with a JSON:API meta document", %{conn: conn} do
    stub_with(DatabaseCheckerMock, DatabaseProbe)

    conn = get(conn, ~p"/api/health")

    assert conn.status == 200
    assert Jason.decode!(conn.resp_body) == %{"meta" => %{"status" => "ok"}}
    assert_json_api_headers(conn)
  end

  for accept <- ["*/*", "application/json", "application/vnd.api+json"] do
    test "[BE_3_1] GET /api/health accepts #{accept}", %{conn: conn} do
      stub(DatabaseCheckerMock, :check, fn _time_limit_ms -> :ok end)

      conn = conn |> put_req_header("accept", unquote(accept)) |> get(~p"/api/health")

      assert conn.status == 200
      assert_json_api_headers(conn)
    end
  end

  test "[BE_5_4] GET /api/health returns 503 with a JSON:API error document when the database is unavailable",
       %{conn: conn} do
    expect(DatabaseCheckerMock, :check, fn _time_limit_ms -> {:error, :unavailable} end)

    conn = get(conn, ~p"/api/health")

    assert conn.status == 503

    assert Jason.decode!(conn.resp_body) == %{
             "errors" => [
               %{
                 "status" => "503",
                 "code" => "service_unavailable",
                 "title" => "Service Unavailable"
               }
             ]
           }

    assert_json_api_headers(conn)
  end

  defp assert_json_api_headers(conn) do
    assert get_resp_header(conn, "content-type") == ["application/vnd.api+json"]
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert_documented(conn)
  end
end
