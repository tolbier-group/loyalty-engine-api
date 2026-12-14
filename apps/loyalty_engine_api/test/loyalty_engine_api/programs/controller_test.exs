defmodule LoyaltyEngineApi.Programs.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore

  @media_type "application/vnd.api+json"

  setup do
    for store <- [
          UserStore,
          TokenStore,
          PartnerStore,
          ProgramStore,
          MemberStore,
          WalletStore,
          LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
        ],
        do: stub_with_adapter(store)

    stub_with_adapter(LedgerStore)

    {:ok, partner} = Partners.register(%{name: "Acme"})

    {:ok, _program} =
      Ledger.create_program(partner.public_id, %{name: "Acme Points", currency: "ACME"})

    {:ok, user} =
      Identity.register_user(%{email: "ada.t33@acme.com", partner_id: partner.public_id})

    {secret, hash} = Identity.UserToken.generate()
    :ok = TokenStore.insert_session(user, hash)

    %{wallet_id: wallet_id} = enrol_member!(%{name: "Grace", email: "grace.t33@example.com"})

    %{session: secret, wallet_id: wallet_id}
  end

  defp signed_in(session), do: put_req_cookie(build_conn(), "le_session", session)

  defp csrf(session) do
    signed_in(session)
    |> get(~p"/api/v1/me")
    |> json_response(200, @media_type)
    |> get_in(["meta", "csrfToken"])
  end

  defp earn(conn, wallet_id, currency, key) do
    document = %{
      "data" => %{
        "type" => "transactions",
        "attributes" => %{"currency" => currency, "amount" => 10}
      }
    }

    conn
    |> put_req_header("content-type", @media_type)
    |> put_req_header("idempotency-key", key)
    |> post(~p"/api/v1/wallets/#{wallet_id}/earn", Jason.encode!(document))
  end

  defp currencies(conn) do
    conn
    |> json_response(200, @media_type)
    |> Map.fetch!("data")
    |> Enum.map(& &1["attributes"]["currency"])
  end

  describe "GET /api/v1/programs" do
    test "[BE_7_6] lists the programs of the signed-in partner user's partner", %{
      session: session
    } do
      conn = get(signed_in(session), ~p"/api/v1/programs")

      assert currencies(conn) == ["ACME"]

      assert %{"data" => [%{"type" => "programs", "attributes" => %{"name" => "Acme Points"}}]} =
               json_response(conn, 200, @media_type)
    end

    test "[BE_7_6] rejects credentials that are sent but invalid", %{conn: conn} do
      conn = conn |> put_req_header("authorization", "Bearer nope") |> get(~p"/api/v1/programs")

      assert %{"errors" => [%{"code" => "unauthenticated"}]} =
               json_response(conn, 401, @media_type)
    end
  end

  describe "the partner's scope over HTTP" do
    test "[BE_7_6] a write with the session cookie needs its CSRF token",
         %{session: session, wallet_id: wallet_id} do
      conn = session |> signed_in() |> earn(wallet_id, "ACME", "order-1")

      assert %{"errors" => [%{"code" => "invalid_csrf_token"}]} =
               json_response(conn, 403, @media_type)
    end
  end

  describe "required authentication" do
    test "[BE_7_9] lists the demo partner's programs to an operator" do
      %{conn: conn} = sign_in_operator(%{conn: build_conn()})
      conn = get(conn, ~p"/api/v1/programs?page[size]=1")

      assert currencies(conn) == ["DEMO"]

      assert %{"meta" => %{"total" => 1}, "links" => %{"next" => nil}} =
               json_response(conn, 200, @media_type)
    end

    test "[BE_7_9] a partner user earns only in their partner's programs, and an operator does not see them",
         %{session: session, wallet_id: wallet_id} do
      token = csrf(session)
      as_partner = fn -> session |> signed_in() |> put_req_header("x-csrf-token", token) end

      conn = earn(as_partner.(), wallet_id, "DEMO", "order-1")

      assert %{"errors" => [%{"code" => "unknown_currency"}]} =
               json_response(conn, 422, @media_type)

      assert %{"data" => %{"id" => transaction_id}} =
               as_partner.()
               |> earn(wallet_id, "ACME", "order-2")
               |> json_response(201, @media_type)

      {:ok, _demo} =
        Ledger.earn_points(
          Partners.demo_partner_id(),
          %{
            wallet_id: wallet_id,
            currency: "DEMO",
            amount: 5,
            idempotency_key: "order-3"
          },
          LoyaltyEngine.TestActors.user!()
        )

      wallet =
        signed_in(session)
        |> get(~p"/api/v1/wallets/#{wallet_id}")
        |> json_response(200, @media_type)

      assert [%{"attributes" => %{"currency" => "ACME", "balance" => 10}}] = wallet["included"]

      %{conn: operator} = sign_in_operator(%{conn: build_conn()})
      conn = get(operator, ~p"/api/v1/transactions/#{transaction_id}")

      assert %{"errors" => [%{"code" => "not_found"}]} = json_response(conn, 404, @media_type)
    end

    for {method, path} <- [
          get: "/api/v1/programs",
          get: "/api/v1/members",
          post: "/api/v1/members",
          get: "/api/v1/members/42/wallets",
          get: "/api/v1/wallets/42",
          post: "/api/v1/wallets/42/earn",
          post: "/api/v1/wallets/42/redeem",
          get: "/api/v1/wallets/42/transactions",
          get: "/api/v1/transactions/42",
          post: "/api/v1/transactions/42/reversal"
        ] do
      test "[BE_7_9] #{method |> to_string() |> String.upcase()} #{path} rejects a request without credentials",
           %{conn: conn} do
        conn = dispatch(conn, @endpoint, unquote(method), unquote(path), nil)

        assert %{"errors" => [%{"code" => "unauthenticated"}]} =
                 json_response(conn, 401, @media_type)

        assert get_resp_header(conn, "www-authenticate") == ["Bearer"]
      end
    end
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
