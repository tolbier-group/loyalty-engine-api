defmodule LoyaltyEngineApi.JsonApi.ResponseTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  alias LoyaltyEngineApi.JsonApi.Response

  defp errors(conn), do: Jason.decode!(conn.resp_body)["errors"]

  test "[BE_8_11] answers a document of another type 409, naming the expected type", %{
    conn: conn
  } do
    conn = Response.send_common_error(conn, {:conflict, "apiKeys"})

    assert conn.status == 409

    assert [%{"status" => "409", "detail" => "the type must be apiKeys"}] = errors(conn)
  end

  test "[BE_8_11] answers a client-generated id 400", %{conn: conn} do
    conn = Response.send_common_error(conn, :client_generated_id)

    assert conn.status == 400
    assert [%{"status" => "400"}] = errors(conn)
  end
end
