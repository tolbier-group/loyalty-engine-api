defmodule LoyaltyEngineApi.JsonApi.ErrorRenderingTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  for accept <- ["application/json", "application/vnd.api+json"] do
    test "[BE_7_3] renders 404 as a JSON:API error for an unknown route requested as #{accept}",
         %{conn: conn} do
      conn = conn |> put_req_header("accept", unquote(accept)) |> get("/api/v1/unknown")

      assert conn.status == 404

      assert Jason.decode!(conn.resp_body) == %{
               "errors" => [%{"status" => "404", "code" => "not_found", "title" => "Not Found"}]
             }
    end
  end
end
