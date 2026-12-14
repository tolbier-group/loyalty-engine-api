defmodule LoyaltyEngineApi.ApiKeys.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

  @media_type "application/vnd.api+json"

  setup do
    for store <- [
          UserStore,
          TokenStore,
          ApiKeyStore,
          PartnerStore,
          ProgramStore
        ],
        do: stub_with_adapter(store)

    {:ok, partner} = Partners.register(%{name: "Keys Inc"})

    {:ok, _program} =
      Ledger.create_program(partner.public_id, %{name: "Keys Points", currency: "KEYS"})

    %{token: token} = user_token!("ada.t22@keys.example", partner_id: partner.public_id)
    %{token: operator} = user_token!("op.t22@keys.example", operator: true)

    %{token: token, operator: operator, partner: partner.public_id}
  end

  defp user_token!(email, attrs) do
    {:ok, user} = Identity.register_user(Map.new([{:email, email} | attrs]))

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    %{user: user, token: secret}
  end

  defp bearer(secret), do: put_req_header(build_conn(), "authorization", "Bearer " <> secret)

  defp create_key(conn, name \\ "Shop") do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(
      ~p"/api/v1/api-keys",
      Jason.encode!(%{"data" => %{"type" => "apiKeys", "attributes" => %{"name" => name}}})
    )
  end

  test "[BE_7_8] a partner user creates a key, shown once, and lists the partner's keys",
       %{token: token} do
    conn = token |> bearer() |> create_key(" Shop ")

    assert %{"data" => %{"id" => id, "attributes" => attributes}} =
             json_response(conn, 201, @media_type)

    assert %{"name" => "Shop", "lastUsedAt" => nil, "revokedAt" => nil} = attributes
    assert "le_live_" <> _ = secret = attributes["key"]
    assert String.starts_with?(secret, attributes["prefix"] <> "_")
    assert get_resp_header(conn, "location") == ["/api/v1/api-keys/#{id}"]

    listed = token |> bearer() |> get(~p"/api/v1/api-keys") |> json_response(200, @media_type)

    assert [%{"id" => ^id, "attributes" => listed_attributes}] = listed["data"]
    refute Map.has_key?(listed_attributes, "key")
    refute listed |> Jason.encode!() |> String.contains?(secret)
  end

  test "[BE_7_8] a partner system reaches the partner's data with its key, until it is revoked",
       %{token: token} do
    %{"data" => %{"id" => id, "attributes" => %{"key" => key}}} =
      token |> bearer() |> create_key() |> json_response(201, @media_type)

    programs = key |> bearer() |> get(~p"/api/v1/programs") |> json_response(200, @media_type)
    assert Enum.map(programs["data"], & &1["attributes"]["currency"]) == ["KEYS"]

    [%{"attributes" => %{"lastUsedAt" => last_used_at}}] =
      token
      |> bearer()
      |> get(~p"/api/v1/api-keys")
      |> json_response(200, @media_type)
      |> Map.fetch!("data")

    assert is_binary(last_used_at)

    revoked =
      token |> bearer() |> delete(~p"/api/v1/api-keys/#{id}") |> json_response(200, @media_type)

    assert is_binary(revoked["data"]["attributes"]["revokedAt"])

    conn = key |> bearer() |> get(~p"/api/v1/programs")
    assert %{"errors" => [%{"code" => "unauthenticated"}]} = json_response(conn, 401, @media_type)
  end

  test "[BE_7_8] an API key does not manage keys or users", %{token: token} do
    %{"data" => %{"attributes" => %{"key" => key}}} =
      token |> bearer() |> create_key() |> json_response(201, @media_type)

    for conn <- [
          key |> bearer() |> get(~p"/api/v1/api-keys"),
          key |> bearer() |> get(~p"/api/v1/me")
        ] do
      assert %{"errors" => [%{"code" => "api_key_not_allowed"}]} = Jason.decode!(conn.resp_body)
      assert conn.status == 403
    end
  end

  test "[BE_7_8] revokes only the partner's keys", %{token: token} do
    {:ok, other} = Partners.register(%{name: "Other Keys Inc"})
    %{token: other_token} = user_token!("grace.t22@other.example", partner_id: other.public_id)

    %{"data" => %{"id" => id}} =
      other_token |> bearer() |> create_key() |> json_response(201, @media_type)

    for path <- ["/api/v1/api-keys/#{id}", "/api/v1/api-keys/42"] do
      conn = token |> bearer() |> delete(path)
      assert %{"errors" => [%{"code" => "not_found"}]} = json_response(conn, 404, @media_type)
    end
  end

  test "[BE_7_8] a key needs a name, and a cookie request needs its CSRF token", %{token: token} do
    conn = token |> bearer() |> create_key("")

    assert [%{"code" => "required", "source" => %{"pointer" => "/data/attributes/name"}}] =
             json_response(conn, 422, @media_type)["errors"]

    {:ok, user} = Identity.register_user(%{email: "lin.t22@keys.example"})
    {secret, hash} = Identity.UserToken.generate()
    :ok = TokenStore.insert_session(user, hash)

    conn = build_conn() |> put_req_cookie("le_session", secret) |> create_key()

    assert %{"errors" => [%{"code" => "invalid_csrf_token"}]} =
             json_response(conn, 403, @media_type)
  end

  test "[BE_7_8] an unknown API key is rejected on the partner's routes" do
    conn = "le_live_unknown_secret" |> bearer() |> get(~p"/api/v1/programs")

    assert %{"errors" => [%{"code" => "unauthenticated"}]} = json_response(conn, 401, @media_type)
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end

  test "[BE_7_22] an operator manages the keys of the partner they name, and a user without roles none",
       %{operator: operator} do
    demo = fn conn -> put_req_header(conn, "x-partner-id", Partners.demo_partner_id()) end

    assert operator |> bearer() |> demo.() |> create_key() |> json_response(201, @media_type)

    assert %{"data" => [_key]} =
             operator
             |> bearer()
             |> demo.()
             |> get(~p"/api/v1/api-keys")
             |> json_response(200, @media_type)

    %{token: nobody} = user_token!("nobody.t22@keys.example", [])

    for conn <- [
          nobody |> bearer() |> get(~p"/api/v1/api-keys"),
          nobody |> bearer() |> create_key()
        ] do
      assert %{"errors" => [%{"code" => "partner_user_required"}]} =
               json_response(conn, 403, @media_type)
    end
  end

  test "[BE_8_17] a partner user archives a revoked key, which leaves the list for good",
       %{token: token, partner: partner} do
    %{"data" => %{"id" => id}} =
      token |> bearer() |> create_key() |> json_response(201, @media_type)

    archive = fn -> token |> bearer() |> post(~p"/api/v1/api-keys/#{id}/archival") end

    assert %{"errors" => [%{"code" => "api_key_active"}]} =
             json_response(archive.(), 409, @media_type)

    token |> bearer() |> delete(~p"/api/v1/api-keys/#{id}") |> json_response(200, @media_type)

    conn = archive.()
    assert conn.status == 204
    assert_documented(conn)

    assert %{"data" => []} =
             token |> bearer() |> get(~p"/api/v1/api-keys") |> json_response(200, @media_type)

    assert %{"errors" => [%{"code" => "not_found"}]} =
             json_response(archive.(), 404, @media_type)

    assert :api_key_archived in audit_actions(partner)
  end

  test "[BE_11_3] a key created with address ranges reaches the partner's data only from them",
       %{token: token, partner: partner} do
    conn =
      token
      |> bearer()
      |> put_req_header("content-type", @media_type)
      |> post(
        ~p"/api/v1/api-keys",
        Jason.encode!(%{
          "data" => %{
            "type" => "apiKeys",
            "attributes" => %{"name" => "Shop", "allowedIps" => ["203.0.113.0/24", "2001:db8::1"]}
          }
        })
      )

    assert %{"data" => %{"attributes" => %{"key" => key, "allowedIps" => allowed_ips}}} =
             json_response(conn, 201, @media_type)

    assert allowed_ips == ["203.0.113.0/24", "2001:db8::1/128"]

    from = fn address -> %{bearer(key) | remote_ip: address} end

    assert from.({203, 0, 113, 7}) |> get(~p"/api/v1/programs") |> json_response(200, @media_type)

    conn = from.({198, 51, 100, 1}) |> get(~p"/api/v1/programs")

    assert %{"errors" => [%{"code" => "api_key_address_not_allowed"}]} =
             json_response(conn, 403, @media_type)

    assert [%{"attributes" => %{"allowedIps" => ^allowed_ips}}] =
             token
             |> bearer()
             |> get(~p"/api/v1/api-keys")
             |> json_response(200, @media_type)
             |> Map.fetch!("data")

    assert :api_key_created in audit_actions(partner)
  end

  test "[BE_11_3] a partner user replaces the address ranges of an active key",
       %{token: token, partner: partner} do
    %{"data" => %{"id" => id, "attributes" => %{"key" => key, "allowedIps" => []}}} =
      token |> bearer() |> create_key() |> json_response(201, @media_type)

    set = fn allowed_ips ->
      token
      |> bearer()
      |> put_req_header("content-type", @media_type)
      |> patch(
        ~p"/api/v1/api-keys/#{id}",
        Jason.encode!(%{
          "data" => %{
            "type" => "apiKeys",
            "id" => id,
            "attributes" => %{"allowedIps" => allowed_ips}
          }
        })
      )
    end

    assert %{"data" => %{"attributes" => %{"allowedIps" => ["203.0.113.7/32"]}}} =
             json_response(set.(["203.0.113.7"]), 200, @media_type)

    conn = key |> bearer() |> get(~p"/api/v1/programs")

    assert %{"errors" => [%{"code" => "api_key_address_not_allowed"}]} =
             json_response(conn, 403, @media_type)

    assert [
             %{
               "code" => "invalid_format",
               "source" => %{"pointer" => "/data/attributes/allowedIps"}
             }
           ] =
             json_response(set.(["203.0.113.7/24"]), 422, @media_type)["errors"]

    assert %{"data" => %{"attributes" => %{"allowedIps" => []}}} =
             json_response(set.([]), 200, @media_type)

    assert key |> bearer() |> get(~p"/api/v1/programs") |> json_response(200, @media_type)
    assert :api_key_allowed_ips_set in audit_actions(partner)

    token |> bearer() |> delete(~p"/api/v1/api-keys/#{id}") |> json_response(200, @media_type)

    assert %{"errors" => [%{"code" => "api_key_revoked"}]} =
             json_response(set.([]), 409, @media_type)

    conn = key |> bearer() |> patch(~p"/api/v1/api-keys/#{id}")

    assert %{"errors" => [%{"code" => "api_key_not_allowed"}]} =
             json_response(conn, 403, @media_type)
  end

  defp audit_actions(partner) do
    {:ok, %{entries: entries}} = Audit.list_entries(%{}, %{partner_id: partner})
    Enum.map(entries, & &1.action)
  end
end
