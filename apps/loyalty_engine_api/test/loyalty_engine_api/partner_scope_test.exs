defmodule LoyaltyEngineApi.PartnerScopeTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  @media_type "application/vnd.api+json"

  setup %{conn: conn} do
    for store <- [
          Identity.Adapters.Ecto.UserStore,
          TokenStore,
          Identity.Adapters.Ecto.ApiKeyStore,
          Partners.Adapters.Ecto.PartnerStore,
          Ledger.Adapters.Ecto.ProgramStore,
          Ledger.Adapters.Ecto.WalletStore,
          Ledger.Adapters.Ecto.LedgerStore,
          Ledger.Adapters.Ecto.OverviewStore,
          LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
          LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
        ],
        do: stub_with_adapter(store)

    {:ok, acme} = Partners.register(%{name: "Acme"})
    {:ok, _program} = Ledger.create_program(acme.public_id, %{name: "Acme", currency: "ACME"})

    %{wallet_id: wallet_id, member_id: ada_id} =
      enrol_member!(%{name: "Ada", email: "ada.t31@example.com"}, acme.public_id)

    {:ok, operator} = Identity.register_user(%{email: "op.t31@example.com", operator: true})

    {:ok, grace} =
      Identity.register_user(%{email: "grace.t31@acme.com", partner_id: acme.public_id})

    {:ok, %{api_key: key, secret: key_secret}} =
      Identity.create_api_key(
        grace,
        acme.public_id,
        %{name: "Shop"},
        LoyaltyEngine.TestActors.test_actor()
      )

    {:ok, ada} = Identity.register_user(%{email: "ada.t31@example.com"})
    ada = TokenStore.link_member(ada, ada_id)
    {:ok, roleless} = Identity.register_user(%{email: "nobody.t31@example.com"})

    %{
      acme: acme.public_id,
      wallet_id: wallet_id,
      operator: operator,
      grace: grace,
      key: key,
      operator_conn: bearer(conn, operator),
      grace_conn: bearer(conn, grace),
      member_conn: bearer(conn, ada),
      roleless_conn: bearer(conn, roleless),
      key_conn: put_req_header(conn, "authorization", "Bearer " <> key_secret)
    }
  end

  defp bearer(conn, user) do
    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    put_req_header(conn, "authorization", "Bearer " <> secret)
  end

  defp acting_for(conn, partner_id), do: put_req_header(conn, "x-partner-id", partner_id)

  defp earn(conn, wallet_id, key) do
    conn
    |> put_req_header("content-type", @media_type)
    |> put_req_header("idempotency-key", key)
    |> post(
      ~p"/api/v1/wallets/#{wallet_id}/earn",
      Jason.encode!(%{
        "data" => %{
          "type" => "transactions",
          "attributes" => %{"currency" => "ACME", "amount" => 10}
        }
      })
    )
  end

  defp create_key(conn) do
    conn
    |> put_req_header("content-type", @media_type)
    |> post(
      ~p"/api/v1/api-keys",
      Jason.encode!(%{"data" => %{"type" => "apiKeys", "attributes" => %{"name" => "POS"}}})
    )
  end

  test "[BE_7_17] a partner user and an API key act for their own partner, recorded as the actor",
       ctx do
    grace_id = ctx.grace.public_id
    key_id = ctx.key.public_id

    assert %{
             "data" => %{
               "relationships" => %{
                 "actor" => %{"data" => %{"type" => "users", "id" => ^grace_id}}
               }
             }
           } =
             ctx.grace_conn |> earn(ctx.wallet_id, "grace-1") |> json_response(201)

    assert %{
             "data" => %{
               "relationships" => %{
                 "actor" => %{"data" => %{"type" => "apiKeys", "id" => ^key_id}}
               }
             }
           } =
             ctx.key_conn |> earn(ctx.wallet_id, "key-1") |> json_response(201)
  end

  test "[BE_7_17] only an operator chooses a partner, and it must exist", ctx do
    demo = Partners.demo_partner_id()

    for conn <- [ctx.grace_conn, ctx.key_conn] do
      assert %{"errors" => [%{"code" => "partner_choice_not_allowed"}]} =
               conn |> acting_for(demo) |> get(~p"/api/v1/programs") |> json_response(403)
    end

    for unknown <- [Ecto.UUID.generate(), "not-a-uuid"] do
      assert %{"errors" => [%{"code" => "partner_not_found"}]} =
               ctx.operator_conn
               |> acting_for(unknown)
               |> get(~p"/api/v1/programs")
               |> json_response(404)
    end
  end

  test "[BE_7_17] an operator manages the API keys of the partner they choose, recorded as the creator",
       ctx do
    body = ctx.operator_conn |> acting_for(ctx.acme) |> create_key() |> json_response(201)
    operator_id = ctx.operator.public_id

    assert %{
             "relationships" => %{
               "createdBy" => %{"data" => %{"type" => "users", "id" => ^operator_id}}
             }
           } =
             body["data"]

    listed = ctx.grace_conn |> get(~p"/api/v1/api-keys") |> json_response(200)
    assert length(listed["data"]) == 2

    assert ctx.key_conn |> get(~p"/api/v1/api-keys") |> json_response(403)
  end

  test "[BE_7_22] an operator must name the partner they act for", ctx do
    for request <- [
          &get(&1, ~p"/api/v1/programs"),
          &get(&1, ~p"/api/v1/api-keys"),
          &get(&1, ~p"/api/v1/users"),
          &earn(&1, ctx.wallet_id, "no-partner"),
          &create_key/1
        ] do
      assert %{"errors" => [%{"code" => "partner_required"}]} =
               ctx.operator_conn |> request.() |> json_response(400)
    end

    assert %{"data" => [%{"attributes" => %{"currency" => "ACME"}}]} =
             ctx.operator_conn
             |> acting_for(ctx.acme)
             |> get(~p"/api/v1/programs")
             |> json_response(200)

    assert %{"data" => [_program]} =
             ctx.grace_conn |> get(~p"/api/v1/programs") |> json_response(200)
  end

  test "[BE_7_22] an operator earns only for the partner they name, recorded as the actor", ctx do
    assert ctx.operator_conn
           |> acting_for(Partners.demo_partner_id())
           |> earn(ctx.wallet_id, "op-demo")
           |> json_response(422)

    body =
      ctx.operator_conn
      |> acting_for(ctx.acme)
      |> earn(ctx.wallet_id, "op-acme")
      |> json_response(201)

    operator_id = ctx.operator.public_id

    assert %{
             "relationships" => %{
               "actor" => %{"data" => %{"type" => "users", "id" => ^operator_id}}
             }
           } =
             body["data"]
  end

  test "[BE_11_14] a user of no partner who is not an operator acts for no partner", ctx do
    %{wallet_id: demo_wallet} = enrol_member!(%{name: "Bob", email: "bob.t31@example.com"})

    for conn <- [ctx.member_conn, ctx.roleless_conn],
        request <- [
          &get(&1, ~p"/api/v1/members"),
          &get(&1, ~p"/api/v1/programs"),
          &earn(&1, demo_wallet, "fallback"),
          &get(&1, ~p"/api/v1/api-keys"),
          &create_key/1,
          &get(&1, ~p"/api/v1/webhook-endpoint")
        ] do
      assert %{"errors" => [%{"code" => "partner_user_required"}]} =
               conn |> request.() |> json_response(403)
    end

    assert ctx.member_conn |> get(~p"/api/v1/me/wallets") |> json_response(200)
  end
end
