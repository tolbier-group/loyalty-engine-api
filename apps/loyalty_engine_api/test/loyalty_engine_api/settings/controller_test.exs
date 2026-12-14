defmodule LoyaltyEngineApi.Settings.ControllerTest do
  # Changes the application environment, so it does not run async.
  use LoyaltyEngineApi.ConnCase, async: false

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Partners

  @media_type "application/vnd.api+json"

  setup do
    for store <- [
          Identity.Adapters.Ecto.UserStore,
          Identity.Adapters.Ecto.ApiKeyStore,
          Identity.Adapters.Ecto.TokenStore,
          Partners.Adapters.Ecto.PartnerStore
        ],
        do: stub_with_adapter(store)

    :ok
  end

  test "[BE_11_4] gives an API key the API's limits in force, the personal tokens' included" do
    {:ok, acme} = Partners.register(%{name: "Acme"})
    {:ok, user} = Identity.register_user(%{email: "grace@acme.com", partner_id: acme.public_id})

    {:ok, %{secret: key}} =
      Identity.create_api_key(
        user,
        user.partner_id,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    conn = build_conn() |> bearer(key) |> get(~p"/api/v1/settings") |> assert_documented()

    assert response_content_type(conn, :json) =~ @media_type

    assert json_response(conn, 200) == %{
             "data" => %{
               "type" => "settings",
               "id" => "current",
               "attributes" => %{
                 "webhooks" => %{
                   "maxAttempts" => 8,
                   "retryDelaysSeconds" => [5, 300, 1_800, 7_200, 18_000, 36_000, 36_000],
                   "responseTimeoutSeconds" => 10,
                   "signatureToleranceSeconds" => 300
                 },
                 "imports" => %{
                   "maxBytes" => 10_000_000,
                   "maxLines" => 50_000,
                   "maxLineBytes" => 10_000
                 },
                 "pagination" => %{"defaultSize" => 20, "maxSize" => 100},
                 "movements" => %{"maxAmount" => 1_000_000_000},
                 "apiKeys" => %{"maxAllowedIps" => 20},
                 "personalTokens" => %{
                   "defaultValiditySeconds" => 86_400,
                   "maxValidityDays" => 30
                 }
               },
               "links" => %{"self" => "/api/v1/settings"}
             }
           }
  end

  test "[BE_11_12] gives any signed-in user the same limits, without a partner" do
    {:ok, operator} = Identity.register_user(%{email: "op@example.com", operator: true})
    {:ok, member} = Identity.register_user(%{email: "ada@example.com"})

    for user <- [operator, member] do
      {:ok, %{secret: token}} =
        Identity.create_personal_token(
          user,
          %{name: "tests"},
          LoyaltyEngine.TestActors.test_actor()
        )

      conn = build_conn() |> bearer(token) |> get(~p"/api/v1/settings")

      assert %{"data" => %{"id" => "current"}} = json_response(conn, 200)
    end
  end

  test "[BE_11_12] answers the values that the configuration sets" do
    previous = Application.fetch_env!(:loyalty_engine, LoyaltyEngine.Imports)

    Application.put_env(
      :loyalty_engine,
      LoyaltyEngine.Imports,
      Keyword.merge(previous, max_bytes: 2_000, max_lines: 3)
    )

    on_exit(fn -> Application.put_env(:loyalty_engine, LoyaltyEngine.Imports, previous) end)
    {:ok, user} = Identity.register_user(%{email: "ada@example.com"})

    {:ok, %{secret: token}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    conn = build_conn() |> bearer(token) |> get(~p"/api/v1/settings")

    assert %{"maxBytes" => 2_000, "maxLines" => 3} =
             json_response(conn, 200)["data"]["attributes"]["imports"]
  end

  test "[BE_11_12] rejects a request without credentials or with a query" do
    conn = get(build_conn(), ~p"/api/v1/settings")

    assert %{"errors" => [%{"code" => "unauthenticated"}]} = json_response(conn, 401)

    {:ok, user} = Identity.register_user(%{email: "ada@example.com"})

    {:ok, %{secret: token}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    conn = build_conn() |> bearer(token) |> get("/api/v1/settings?page[size]=5")

    assert %{"errors" => [%{"code" => "bad_request"}]} = json_response(conn, 400)
  end

  defp bearer(conn, secret), do: put_req_header(conn, "authorization", "Bearer " <> secret)
end
