defmodule LoyaltyEngineApi.Wallets.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore

  @media_type "application/vnd.api+json"

  setup :verify_on_exit!

  setup do
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.UserStore)
    stub_with_adapter(LoyaltyEngine.Identity.Adapters.Ecto.TokenStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Ecto.MemberStore)
    stub_with_adapter(LoyaltyEngine.Bridges.MemberIdentities)

    stub_with_adapter(MemberStore)
    stub_with_adapter(LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore)
    stub_with_adapter(LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer)
    stub_with_adapter(WalletStore)

    enrol_member!(%{name: "Ada", email: "ada.t37@example.com"})
  end

  setup :sign_in_operator

  describe "GET /api/v1/wallets/:id" do
    for id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] GET /api/v1/wallets/#{id} returns 404 for an unknown wallet", %{conn: conn} do
        conn = get(conn, "/api/v1/wallets/" <> unquote(id))

        assert %{"errors" => [%{"status" => "404", "code" => "not_found"}]} =
                 json_response(conn, 404, @media_type)
      end
    end

    test "[BE_7_3] GET /api/v1/wallets/:id returns 400 for a query parameter",
         %{conn: conn, wallet_id: wallet_id} do
      conn = get(conn, "/api/v1/wallets/#{wallet_id}?include=member")

      assert %{"errors" => [%{"status" => "400", "code" => "bad_request"}]} =
               json_response(conn, 400, @media_type)
    end

    test "[BE_7_3] GET /api/v1/wallets/:id returns the wallet, its member, and no accounts yet",
         %{conn: conn, member_id: member_id, wallet_id: wallet_id} do
      conn = get(conn, ~p"/api/v1/wallets/#{wallet_id}")

      assert json_response(conn, 200, @media_type) == %{
               "data" => %{
                 "type" => "wallets",
                 "id" => wallet_id,
                 "relationships" => %{
                   "member" => %{"data" => %{"type" => "members", "id" => member_id}},
                   "accounts" => %{"data" => []}
                 },
                 "links" => %{"self" => "/api/v1/wallets/#{wallet_id}"}
               },
               "included" => []
             }
    end
  end

  describe "GET /api/v1/members/:id/wallets" do
    test "[BE_7_3] GET /api/v1/members/:id/wallets returns an empty page after the last",
         %{conn: conn, member_id: member_id} do
      conn = get(conn, "/api/v1/members/#{member_id}/wallets?page[number]=2&page[size]=1")

      assert %{"data" => [], "meta" => %{"total" => 1}, "links" => links} =
               json_response(conn, 200, @media_type)

      assert links["prev"] == "/api/v1/members/#{member_id}/wallets?page[number]=1&page[size]=1"
    end

    test "[BE_7_3] GET /api/v1/members/:id/wallets links with the member's id as stored",
         %{conn: conn, member_id: member_id} do
      conn = get(conn, "/api/v1/members/#{String.upcase(member_id)}/wallets")

      assert json_response(conn, 200, @media_type)["links"]["first"] ==
               "/api/v1/members/#{member_id}/wallets?page[number]=1&page[size]=20"
    end

    for id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] GET /api/v1/members/#{id}/wallets returns 404 for an unknown member",
           %{conn: conn} do
        conn = get(conn, "/api/v1/members/" <> unquote(id) <> "/wallets")

        assert %{"errors" => [%{"status" => "404", "code" => "not_found"}]} =
                 json_response(conn, 404, @media_type)
      end
    end

    for query <- ["page[size]=0", "page[number]=x", "sort=balance"] do
      test "[BE_7_3] GET /api/v1/members/:id/wallets returns 400 for #{query}",
           %{conn: conn, member_id: member_id} do
        conn = get(conn, "/api/v1/members/#{member_id}/wallets?" <> unquote(query))

        assert %{"errors" => [%{"status" => "400", "code" => "bad_request"}]} =
                 json_response(conn, 400, @media_type)
      end
    end

    test "[BE_7_3] GET /api/v1/members/:id/wallets lists the member's wallets with pagination",
         %{conn: conn, member_id: member_id, wallet_id: wallet_id} do
      conn = get(conn, ~p"/api/v1/members/#{member_id}/wallets")

      path = "/api/v1/members/#{member_id}/wallets"

      assert json_response(conn, 200, @media_type) == %{
               "data" => [
                 %{
                   "type" => "wallets",
                   "id" => wallet_id,
                   "relationships" => %{
                     "member" => %{"data" => %{"type" => "members", "id" => member_id}},
                     "accounts" => %{"data" => []}
                   },
                   "links" => %{"self" => "/api/v1/wallets/#{wallet_id}"}
                 }
               ],
               "included" => [],
               "links" => %{
                 "first" => "#{path}?page[number]=1&page[size]=20",
                 "prev" => nil,
                 "next" => nil,
                 "last" => "#{path}?page[number]=1&page[size]=20"
               },
               "meta" => %{"total" => 1}
             }
    end
  end

  test "[BE_7_3] GET /api/v1/members/:id/wallets returns 400 for a page whose offset does not fit in a bigint",
       %{conn: conn, member_id: member_id} do
    conn = get(conn, "/api/v1/members/#{member_id}/wallets?page[number]=9223372036854775807")

    assert %{"errors" => [%{"status" => "400"}]} = json_response(conn, 400, @media_type)
  end

  test "[BE_7_3] GET /api/v1/wallets/:id includes an account with its balance per program",
       %{conn: conn, wallet_id: wallet_id} do
    stub_with_adapter(LedgerStore)

    {:ok, _earn} =
      LoyaltyEngine.Ledger.earn_points(
        LoyaltyEngine.Partners.demo_partner_id(),
        %{
          wallet_id: wallet_id,
          currency: "DEMO",
          amount: 100,
          idempotency_key: "order-42"
        },
        LoyaltyEngine.TestActors.user!()
      )

    document = json_response(get(conn, ~p"/api/v1/wallets/#{wallet_id}"), 200, @media_type)

    assert %{
             "data" => %{
               "relationships" => %{
                 "accounts" => %{"data" => [%{"type" => "accounts", "id" => account_id}]}
               }
             },
             "included" => [
               %{
                 "type" => "accounts",
                 "id" => account_id,
                 "attributes" => %{"currency" => "DEMO", "balance" => 100},
                 "relationships" => %{
                   "wallet" => %{"data" => %{"type" => "wallets", "id" => ^wallet_id}}
                 }
               }
             ]
           } = document
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
