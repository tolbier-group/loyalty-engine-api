defmodule LoyaltyEngineApi.Activity.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  @media_type "application/vnd.api+json"

  setup %{conn: conn} do
    for store <- [
          Identity.Adapters.Ecto.UserStore,
          Identity.Adapters.Ecto.ApiKeyStore,
          Identity.Adapters.Ecto.TokenStore,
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

    {:ok, _program} =
      Ledger.create_program(acme.public_id, %{name: "Acme Points", currency: "ACME"})

    {:ok, user} =
      Identity.register_user(%{email: "grace.t21@acme.com", partner_id: acme.public_id})

    {:ok, %{secret: key}} =
      Identity.create_api_key(
        user,
        user.partner_id,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    %{member_id: member_id, wallet_id: wallet_id} =
      enrol_member!(%{name: "Ada", email: "ada.t21@example.com"}, acme.public_id)

    earn = fn amount, key ->
      {:ok, transaction} =
        Ledger.earn_points(
          acme.public_id,
          %{
            wallet_id: wallet_id,
            currency: "ACME",
            amount: amount,
            idempotency_key: key
          },
          LoyaltyEngine.TestActors.user!()
        )

      transaction
    end

    _first = earn.(100, "e-1")
    second = earn.(20, "e-2")

    {:ok, _redeem} =
      Ledger.redeem_points(
        acme.public_id,
        %{
          wallet_id: wallet_id,
          currency: "ACME",
          amount: 30,
          idempotency_key: "r-1"
        },
        LoyaltyEngine.TestActors.user!()
      )

    {:ok, _reversal} =
      Ledger.reverse_transaction(
        acme.public_id,
        %{
          transaction_id: second.public_id,
          reason: "refund",
          idempotency_key: "v-1"
        },
        LoyaltyEngine.TestActors.user!()
      )

    # Another partner's activity, which Acme must not see.
    enrol_member!(%{name: "Lin", email: "lin.t21@example.com"})

    %{
      acme: acme,
      member_id: member_id,
      wallet_id: wallet_id,
      conn: put_req_header(conn, "authorization", "Bearer " <> key)
    }
  end

  describe "GET /api/v1/activity" do
    test "[BE_7_11] rejects query parameters and requests without credentials", %{conn: conn} do
      assert conn |> get(~p"/api/v1/activity?page[size]=5") |> response(400)
      assert build_conn() |> get(~p"/api/v1/activity") |> response(401)
    end

    test "[BE_8_13] summarizes the partner's members and net points per program, without transactions",
         %{conn: conn, acme: acme} do
      body = conn |> get(~p"/api/v1/activity") |> json_response(200, @media_type)
      acme_id = acme.public_id

      assert %{
               "type" => "activities",
               "id" => ^acme_id,
               "attributes" => %{
                 "memberCount" => 1,
                 "programs" => [
                   %{
                     "currency" => "ACME",
                     "name" => "Acme Points",
                     "earned" => 100,
                     "redeemed" => 30,
                     "outstanding" => 70
                   }
                 ]
               }
             } = body["data"]

      refute Map.has_key?(body["data"], "relationships")
      refute Map.has_key?(body, "included")
    end
  end

  describe "GET /api/v1/activity for an operator" do
    test "[BE_7_18] gives any partner's activity to an operator who names it", %{
      conn: conn,
      acme: acme
    } do
      %{conn: operator_conn} = sign_in_operator(%{conn: Phoenix.ConnTest.build_conn()})
      acme_id = acme.public_id

      body =
        operator_conn
        |> put_req_header("x-partner-id", acme_id)
        |> get(~p"/api/v1/activity")
        |> json_response(200, @media_type)

      assert body == conn |> get(~p"/api/v1/activity") |> json_response(200, @media_type)
      assert %{"data" => %{"id" => ^acme_id}} = body
    end
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
