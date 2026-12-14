defmodule LoyaltyEngineApi.Operator.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Partners

  @media_type "application/vnd.api+json"

  setup :verify_on_exit!

  setup do
    for store <- [
          Identity.Adapters.Ecto.UserStore,
          Identity.Adapters.Ecto.TokenStore,
          Identity.Adapters.Ecto.ApiKeyStore,
          Partners.Adapters.Ecto.PartnerStore,
          Ledger.Adapters.Ecto.ProgramStore,
          Ledger.Adapters.Ecto.WalletStore,
          Ledger.Adapters.Ecto.LedgerStore,
          Ledger.Adapters.Ecto.OverviewStore,
          LoyaltyEngine.Members.Adapters.Ecto.MemberStore,
          LoyaltyEngine.Bridges.MemberIdentities,
          LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
        ],
        do: stub_with_adapter(store)

    {:ok, acme} = Partners.register(%{name: "Acme"})

    {:ok, _program} =
      Ledger.create_program(acme.public_id, %{name: "Acme Points", currency: "ACME"})

    attrs = %{name: "Ada", email: "ada.t29@example.com"}

    %{member_id: member_id, wallet_id: wallet_id} =
      enrol_member!(Map.put(attrs, :customer_reference, "A-1"), acme.public_id)

    enrol_member!(Map.put(attrs, :customer_reference, "D-1"))

    {:ok, _earned} =
      Ledger.earn_points(
        acme.public_id,
        %{
          wallet_id: wallet_id,
          currency: "ACME",
          amount: 30,
          idempotency_key: "operator-test"
        },
        LoyaltyEngine.TestActors.user!()
      )

    %{acme: acme, member_id: member_id}
  end

  defp partner_user(%{conn: conn, acme: acme}) do
    {:ok, user} =
      Identity.register_user(%{email: "grace.t29@acme.com", partner_id: acme.public_id})

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    {:ok, %{secret: key}} =
      Identity.create_api_key(
        user,
        user.partner_id,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    %{
      user_conn: put_req_header(conn, "authorization", "Bearer " <> secret),
      key_conn: put_req_header(conn, "authorization", "Bearer " <> key)
    }
  end

  @routes [
    "/api/v1/operator/partners",
    "/api/v1/operator/partners/00000000-0000-4000-8000-000000000001",
    "/api/v1/operator/members",
    "/api/v1/operator/members/00000000-0000-4000-8000-000000000001"
  ]

  describe "the operator role" do
    setup :partner_user

    test "[BE_7_10] is required: no credentials get 401, an API key or a partner user 403", %{
      conn: conn,
      user_conn: user_conn,
      key_conn: key_conn
    } do
      for route <- @routes do
        assert %{"errors" => [%{"status" => "401"}]} = conn |> get(route) |> json_response(401)

        assert %{"errors" => [%{"code" => "api_key_not_allowed"}]} =
                 key_conn |> get(route) |> json_response(403)

        assert %{"errors" => [%{"code" => "operator_required"}]} =
                 user_conn |> get(route) |> json_response(403)
      end
    end
  end

  describe "GET /api/v1/operator/partners" do
    setup :sign_in_operator

    test "[BE_7_10] lists every partner with its programs and number of members", %{
      conn: conn,
      acme: acme
    } do
      conn = get(conn, ~p"/api/v1/operator/partners")
      body = conn |> json_response(200, @media_type)

      assert %{"meta" => %{"total" => 2}} = body
      acme_id = acme.public_id
      [demo, acme_resource] = body["data"]

      assert demo["id"] == Partners.demo_partner_id()
      assert demo["attributes"]["memberCount"] == 1

      assert %{
               "type" => "partners",
               "id" => ^acme_id,
               "attributes" => %{"name" => "Acme", "memberCount" => 1},
               "relationships" => %{"programs" => %{"data" => [%{"type" => "programs"}]}}
             } = acme_resource

      assert "ACME" in Enum.map(body["included"], & &1["attributes"]["currency"])
    end

    test "[BE_7_10] fetches one partner, and an unknown one is not found", %{
      conn: conn,
      acme: acme
    } do
      body =
        conn
        |> get(~p"/api/v1/operator/partners/#{acme.public_id}")
        |> json_response(200, @media_type)

      assert %{"data" => %{"attributes" => %{"name" => "Acme"}}, "included" => [%{"id" => _}]} =
               body

      assert conn
             |> get(~p"/api/v1/operator/partners/#{Ecto.UUID.generate()}")
             |> json_response(404)

      assert conn |> get(~p"/api/v1/operator/partners?page[size]=0") |> json_response(400)
    end
  end

  describe "GET /api/v1/operator/members" do
    setup :sign_in_operator

    test "[BE_7_10] lists every member with every enrolment and their balances in every program",
         %{conn: conn, member_id: member_id} do
      conn = get(conn, ~p"/api/v1/operator/members")
      body = conn |> json_response(200, @media_type)

      assert %{"meta" => %{"total" => 1}, "data" => [member]} = body
      assert %{"id" => ^member_id, "attributes" => %{"email" => "ada.t29@example.com"}} = member

      assert member["attributes"]["enrolments"]
             |> Enum.map(&{&1["partnerName"], &1["customerReference"]})
             |> Enum.sort() == [{"Acme", "A-1"}, {"Demo partner", "D-1"}]

      balances =
        for %{"type" => "accounts", "attributes" => attributes} <- body["included"],
            do: {attributes["currency"], attributes["balance"]}

      assert balances == [{"ACME", 30}]
    end

    test "[BE_7_10] fetches one member, and an unknown one is not found", %{
      conn: conn,
      member_id: member_id
    } do
      body =
        conn |> get(~p"/api/v1/operator/members/#{member_id}") |> json_response(200, @media_type)

      assert %{"data" => %{"id" => ^member_id, "attributes" => %{"enrolments" => [_, _]}}} = body
      assert conn |> get(~p"/api/v1/operator/members/not-a-uuid") |> json_response(404)
    end
  end

  describe "POST /api/v1/operator/partners" do
    defp onboard(conn, attributes) do
      conn
      |> put_req_header("content-type", @media_type)
      |> post(
        ~p"/api/v1/operator/partners",
        Jason.encode!(%{"data" => %{"type" => "partners", "attributes" => attributes}})
      )
    end

    @onboarding %{
      "name" => "Globex",
      "programName" => "Globex Miles",
      "currency" => "GLOB",
      "userEmail" => "hank.t29@globex.com"
    }

    test "[BE_7_13] is for operators only", %{conn: conn} = context do
      %{user_conn: user_conn, key_conn: key_conn} = partner_user(context)

      assert conn |> onboard(@onboarding) |> json_response(401)
      assert key_conn |> onboard(@onboarding) |> json_response(403)
      assert user_conn |> onboard(@onboarding) |> json_response(403)
    end

    test "[BE_7_13] onboards a partner with its first program and user, who is invited",
         context do
      %{conn: conn} = sign_in_operator(context)
      test = self()

      expect(SignInLinkSenderMock, :deliver_invitation, fn to, link, partner ->
        send(test, {:invitation, to, link, partner})
        :ok
      end)

      conn = onboard(conn, @onboarding)
      body = json_response(conn, 201, @media_type)

      assert %{
               "data" => %{
                 "id" => id,
                 "type" => "partners",
                 "attributes" => %{"name" => "Globex", "memberCount" => 0}
               },
               "included" => [
                 %{"attributes" => %{"name" => "Globex Miles", "currency" => "GLOB"}}
               ]
             } = body

      assert get_resp_header(conn, "location") == ["/api/v1/operator/partners/#{id}"]

      assert_received {:invitation, "hank.t29@globex.com",
                       "https://app.test/sign-in#token=" <> token, "Globex"}

      assert {:ok, %{user: %{partner_id: ^id}}} = Identity.sign_in(token)
    end

    test "[BE_7_13] rejects invalid and taken values, and creates nothing", context do
      %{conn: conn} = sign_in_operator(context)
      expect(SignInLinkSenderMock, :deliver_invitation, 0, fn _to, _link, _partner -> :ok end)
      {:ok, _user} = Identity.register_user(%{email: "taken.t29@example.com"})

      assert %{"errors" => [%{"source" => %{"pointer" => "/data/attributes/name"}}]} =
               conn |> onboard(%{@onboarding | "name" => ""}) |> json_response(422, @media_type)

      for {attribute, taken} <- [
            {"name", "Acme"},
            {"currency", "ACME"},
            {"userEmail", "taken.t29@example.com"}
          ] do
        body =
          conn |> onboard(%{@onboarding | attribute => taken}) |> json_response(422, @media_type)

        pointer = "/data/attributes/" <> attribute
        assert %{"errors" => [%{"code" => "taken", "source" => %{"pointer" => ^pointer}}]} = body
      end

      assert %{"meta" => %{"total" => 2}} =
               conn |> get(~p"/api/v1/operator/partners") |> json_response(200, @media_type)
    end
  end

  describe "GET /api/v1/operator/summary" do
    test "[BE_7_18] is for operators only", %{conn: conn} = context do
      %{user_conn: user_conn, key_conn: key_conn} = partner_user(context)

      assert conn |> get(~p"/api/v1/operator/summary") |> json_response(401)
      assert key_conn |> get(~p"/api/v1/operator/summary") |> json_response(403)
      assert user_conn |> get(~p"/api/v1/operator/summary") |> json_response(403)
    end

    test "[BE_7_18] counts the partners and members, and sums the points of every program",
         %{acme: acme} = context do
      %{conn: conn} = sign_in_operator(context)
      acme_id = acme.public_id
      body = conn |> get(~p"/api/v1/operator/summary") |> json_response(200, @media_type)

      assert %{
               "data" => %{
                 "type" => "platformSummaries",
                 "id" => "platform",
                 "attributes" => %{
                   "partnerCount" => 2,
                   "memberCount" => 1,
                   "programs" => programs
                 },
                 "links" => %{"self" => "/api/v1/operator/summary"}
               }
             } = body

      assert %{
               "partnerId" => ^acme_id,
               "partnerName" => "Acme",
               "name" => "Acme Points",
               "earned" => 30,
               "redeemed" => 0,
               "outstanding" => 30
             } = Enum.find(programs, &(&1["currency"] == "ACME"))

      assert Enum.any?(programs, &(&1["partnerId"] == Partners.demo_partner_id()))
    end

    test "[BE_7_18] rejects query parameters", context do
      %{conn: conn} = sign_in_operator(context)

      assert conn |> get(~p"/api/v1/operator/summary?page[size]=1") |> json_response(400)
    end
  end

  describe "GET /api/v1/operator/members?filter[email]=" do
    setup :sign_in_operator

    setup %{acme: acme} do
      for {reference, email} <- [
            {"A-2", "Ada.Byron.t29@example.com"},
            {"A-3", "grace.t29@example.com"}
          ],
          do:
            enrol_member!(
              %{customer_reference: reference, name: "M", email: email},
              acme.public_id
            )

      :ok
    end

    test "[BE_7_19] finds members by a part of their email, in any case, keeping the filter in the links",
         %{conn: conn} do
      body =
        conn
        |> get(~p"/api/v1/operator/members?filter[email]=ADA&page[size]=1")
        |> json_response(200, @media_type)

      assert %{"meta" => %{"total" => 2}, "data" => [%{"attributes" => %{"email" => email}}]} =
               body

      assert email =~ ~r/ada/i
      assert body["links"]["next"] =~ "filter[email]=ADA"

      next = conn |> get(body["links"]["next"]) |> json_response(200, @media_type)
      assert [%{"attributes" => %{"email" => other}}] = next["data"]
      assert other =~ ~r/ada/i and other != email
    end

    test "[BE_7_19] finds no member for an email nobody has", %{conn: conn} do
      assert %{"data" => [], "meta" => %{"total" => 0}} =
               conn
               |> get(~p"/api/v1/operator/members?filter[email]=nobody")
               |> json_response(200, @media_type)
    end

    test "[BE_7_19] rejects an empty email and another filter", %{conn: conn} do
      for query <- ["filter[email]=", "filter[name]=Ada", "filter=ada"] do
        assert %{"errors" => [%{"code" => "bad_request"}]} =
                 conn |> get("/api/v1/operator/members?" <> query) |> json_response(400)
      end
    end
  end

  describe "GET /api/v1/operator/members?filter[partner]=" do
    setup :sign_in_operator

    setup %{acme: acme} do
      {:ok, globex} = Partners.register(%{name: "Globex"})

      {:ok, _program} =
        Ledger.create_program(globex.public_id, %{name: "Globex", currency: "GLOB"})

      for {partner, reference, email} <- [
            {acme, "A-2", "ada.byron.t29@example.com"},
            {acme, "A-3", "grace.t29@example.com"},
            {globex, "G-1", "ada.king.t29@example.com"}
          ],
          do:
            enrol_member!(
              %{customer_reference: reference, name: "M", email: email},
              partner.public_id
            )

      %{globex: globex}
    end

    test "[BE_7_25] finds a partner's members, by email too, keeping both filters in the links",
         %{conn: conn, acme: acme, globex: globex} do
      assert %{
               "meta" => %{"total" => 1},
               "data" => [%{"attributes" => %{"email" => "ada.king.t29@example.com"}}]
             } =
               conn
               |> get(~p"/api/v1/operator/members?filter[partner]=#{globex.public_id}")
               |> json_response(200, @media_type)

      body =
        conn
        |> get(
          "/api/v1/operator/members?filter[partner]=#{acme.public_id}&filter[email]=BYRON&page[size]=1"
        )
        |> json_response(200, @media_type)

      assert %{
               "meta" => %{"total" => 1},
               "data" => [%{"attributes" => %{"email" => "ada.byron.t29@example.com"}}]
             } = body

      assert body["links"]["first"] =~ "filter[email]=BYRON&filter[partner]=#{acme.public_id}&"
    end

    test "[BE_7_25] finds no member for a partner id that is not a UUID, and rejects an empty one",
         %{conn: conn} do
      assert %{"data" => [], "meta" => %{"total" => 0}} =
               conn
               |> get(~p"/api/v1/operator/members?filter[partner]=nobody")
               |> json_response(200, @media_type)

      assert conn |> get("/api/v1/operator/members?filter[partner]=") |> json_response(400)
    end
  end

  describe "GET /api/v1/operator/reconciliation" do
    test "[BE_7_20] is for operators only", %{conn: conn} = context do
      %{user_conn: user_conn, key_conn: key_conn} = partner_user(context)

      assert conn |> get(~p"/api/v1/operator/reconciliation") |> json_response(401)
      assert key_conn |> get(~p"/api/v1/operator/reconciliation") |> json_response(403)
      assert user_conn |> get(~p"/api/v1/operator/reconciliation") |> json_response(403)
    end

    test "[BE_7_20] reports a ledger that reconciles", context do
      %{conn: conn} = sign_in_operator(context)

      assert %{
               "data" => %{
                 "type" => "reconciliations",
                 "id" => "ledger",
                 "attributes" => %{"reconciled" => true, "discrepancies" => []},
                 "links" => %{"self" => "/api/v1/operator/reconciliation"}
               }
             } =
               conn
               |> get(~p"/api/v1/operator/reconciliation")
               |> json_response(200, @media_type)
    end

    test "[BE_7_20] reports each discrepancy with its kind, subject, currency, and amounts",
         context do
      %{conn: conn} = sign_in_operator(context)

      %{rows: [[account_id]]} =
        Repo.query!(
          "UPDATE ledger.accounts SET balance = 35 WHERE wallet_id IS NOT NULL AND balance = 30 " <>
            "RETURNING public_id::text"
        )

      body =
        conn |> get(~p"/api/v1/operator/reconciliation") |> json_response(200, @media_type)

      assert body["data"]["attributes"] == %{
               "reconciled" => false,
               "discrepancies" => [
                 %{
                   "kind" => "balance_mismatch",
                   "subject" => %{"type" => "accounts", "id" => account_id},
                   "currency" => "ACME",
                   "expected" => 30,
                   "actual" => 35
                 }
               ]
             }
    end

    test "[BE_7_20] rejects query parameters", context do
      %{conn: conn} = sign_in_operator(context)

      assert conn |> get(~p"/api/v1/operator/reconciliation?page[size]=1") |> json_response(400)
    end
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
