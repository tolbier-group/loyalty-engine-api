defmodule LoyaltyEngineApi.VersioningTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore

  setup do
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.UserStore)
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)

    stub_with_adapter(MemberStore)
    stub_with_adapter(WalletStore)
    stub_with_adapter(LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore)

    :ok
  end

  setup :sign_in_operator

  test "[BE_7_3] GET /api/v1/members serves the members, with links under /api/v1", %{conn: conn} do
    body = conn |> get("/api/v1/members") |> json_api_response(200)

    assert body["links"]["first"] =~ ~r{^/api/v1/members\?}
  end

  test "[BE_7_3] the health check stays unversioned at /api/health", %{conn: conn} do
    assert conn |> get("/api/v1/health") |> response(404)
  end

  test "[BE_7_3] the OpenAPI document describes /api/v1 and the health check, not the legacy routes",
       %{conn: conn} do
    paths = conn |> get("/api/openapi") |> json_response(200) |> Map.fetch!("paths") |> Map.keys()

    assert "/api/v1/members" in paths
    assert "/api/health" in paths
    assert Enum.all?(paths, &(&1 == "/api/health" or String.starts_with?(&1, "/api/v1/")))
  end

  test "[BE_7_4] GET /api/members no longer answers, now that the web client uses /api/v1",
       %{conn: conn} do
    assert conn |> get("/api/members") |> response(404)
  end

  test "[BE_7_4] every resource route is under /api/v1, and only the health check and the reference are not" do
    unversioned =
      for %{path: path} <- LoyaltyEngineApi.Router.__routes__(),
          not String.starts_with?(path, "/api/v1/"),
          uniq: true,
          do: path

    assert Enum.sort(unversioned) == ["/api/docs", "/api/health", "/api/openapi"]
  end

  defp json_api_response(conn, status) do
    assert conn.status == status
    assert get_resp_header(conn, "content-type") == ["application/vnd.api+json"]
    Jason.decode!(conn.resp_body)
  end
end
