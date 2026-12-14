defmodule LoyaltyEngineApi.Operator.AuditEntriesControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Mox
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Audit.EntryRecorderMock
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.SignInLinkSenderMock
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Members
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
          LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
        ],
        do: stub_with_adapter(store)

    stub(SignInLinkSenderMock, :deliver_invitation, fn _email, _link, _partner -> :ok end)

    {:ok, acme} = Partners.register(%{name: "Acme"})

    {:ok, _program} =
      Ledger.create_program(acme.public_id, %{name: "Acme Points", currency: "ACME"})

    {:ok, grace} =
      Identity.register_user(%{email: "grace.t28@acme.com", partner_id: acme.public_id})

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        grace,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    %{acme: acme, grace_conn: bearer(build_conn(), secret)}
  end

  # The setup's tokens, Grace's and then the operator's, are recorded too, as
  # the test actor, so they are the oldest entries (D57).

  setup :sign_in_operator

  defp bearer(conn, secret), do: put_req_header(conn, "authorization", "Bearer " <> secret)

  defp write(conn, method, path, document \\ nil, key \\ nil) do
    conn
    |> put_req_header("content-type", @media_type)
    |> then(&if key, do: put_req_header(&1, "idempotency-key", key), else: &1)
    |> dispatch(@endpoint, method, path, document && Jason.encode!(document))
  end

  defp resource(type, attributes), do: %{"data" => %{"type" => type, "attributes" => attributes}}

  defp entries(conn, query \\ "") do
    body = conn |> get("/api/v1/operator/audit-entries" <> query) |> json_response(200)
    body["data"]
  end

  defp summary(entry) do
    attributes = entry["attributes"]

    {attributes["action"], attributes["actor"]["type"], attributes["actor"]["label"],
     attributes["partner"] && attributes["partner"]["name"], attributes["subject"]["type"]}
  end

  test "[BE_7_21] records every action that changes state, which an operator reads newest first",
       %{conn: conn, grace_conn: grace} do
    enrolment =
      resource("members", %{
        "customerReference" => "C-1",
        "name" => "Ada",
        "email" => "ada.t28@example.com"
      })

    member = grace |> write(:post, "/api/v1/members", enrolment) |> json_response(201)
    [wallet] = member["data"]["relationships"]["wallets"]["data"]
    earn = resource("transactions", %{"currency" => "ACME", "amount" => 50})

    grace
    |> write(:post, "/api/v1/wallets/#{wallet["id"]}/earn", earn, "audit-earn")
    |> json_response(201)

    redeem = resource("transactions", %{"currency" => "ACME", "amount" => 10})

    redeemed =
      grace
      |> write(:post, "/api/v1/wallets/#{wallet["id"]}/redeem", redeem, "audit-redeem")
      |> json_response(201)

    reversal = resource("transactions", %{"reason" => "correction"})

    grace
    |> write(
      :post,
      "/api/v1/transactions/#{redeemed["data"]["id"]}/reversal",
      reversal,
      "audit-reverse"
    )
    |> json_response(201)

    key =
      grace
      |> write(:post, "/api/v1/api-keys", resource("apiKeys", %{"name" => "POS"}))
      |> json_response(201)

    grace |> write(:delete, "/api/v1/api-keys/#{key["data"]["id"]}") |> json_response(200)

    token =
      grace
      |> write(:post, "/api/v1/me/tokens", resource("personalTokens", %{"name" => "CLI"}))
      |> json_response(201)

    assert grace
           |> write(:delete, "/api/v1/me/tokens/#{token["data"]["id"]}")
           |> Map.fetch!(:status) == 204

    onboarding = resource("partners", %{"name" => "Globex", "currency" => "GLOB"})
    conn |> write(:post, "/api/v1/operator/partners", onboarding) |> json_response(201)

    assert conn |> entries() |> Enum.map(&summary/1) == [
             {"partner_onboarded", "users", conn_label(conn), "Globex", "partners"},
             {"personal_token_revoked", "users", "grace.t28@acme.com", "Acme", "personalTokens"},
             {"personal_token_created", "users", "grace.t28@acme.com", "Acme", "personalTokens"},
             {"api_key_revoked", "users", "grace.t28@acme.com", "Acme", "apiKeys"},
             {"api_key_created", "users", "grace.t28@acme.com", "Acme", "apiKeys"},
             {"transaction_reversed", "users", "grace.t28@acme.com", "Acme", "transactions"},
             {"points_redeemed", "users", "grace.t28@acme.com", "Acme", "transactions"},
             {"points_earned", "users", "grace.t28@acme.com", "Acme", "transactions"},
             {"member_enrolled", "users", "grace.t28@acme.com", "Acme", "members"},
             {"personal_token_created", "users", "test@example.com", nil, "personalTokens"},
             {"personal_token_created", "users", "test@example.com", "Acme", "personalTokens"}
           ]
  end

  test "[BE_7_21] names an API key as the actor, and a retried request is recorded once",
       %{conn: conn, grace_conn: grace, acme: acme} do
    key =
      grace
      |> write(:post, "/api/v1/api-keys", resource("apiKeys", %{"name" => "POS"}))
      |> json_response(201)

    pos = bearer(build_conn(), key["data"]["attributes"]["key"])

    %{wallet_id: wallet_id} =
      enrol_member!(%{name: "Ada", email: "ada.t28@example.com"}, acme.public_id)

    earn = resource("transactions", %{"currency" => "ACME", "amount" => 50})

    for _attempt <- 1..2 do
      pos
      |> write(:post, "/api/v1/wallets/#{wallet_id}/earn", earn, "audit-retry")
      |> json_response(201)
    end

    assert [earned, _enrolled, _key_created, _operator_token, _grace_token] = entries(conn)

    assert %{
             "action" => "points_earned",
             "actor" => %{"type" => "apiKeys", "id" => key_id, "label" => "POS"},
             "partner" => %{"id" => partner_id, "name" => "Acme"},
             "subject" => %{"type" => "transactions", "id" => _transaction_id},
             "occurredAt" => _at
           } = earned["attributes"]

    assert key_id == key["data"]["id"]
    assert partner_id == acme.public_id
    assert earned["type"] == "auditEntries"
  end

  test "[BE_7_21] pages the log and filters it by partner, keeping the filter in its links",
       %{conn: conn, grace_conn: grace, acme: acme} do
    grace
    |> write(:post, "/api/v1/me/tokens", resource("personalTokens", %{"name" => "CLI"}))
    |> json_response(201)

    conn
    |> write(
      :post,
      "/api/v1/operator/partners",
      resource("partners", %{"name" => "Globex", "currency" => "GLOB"})
    )
    |> json_response(201)

    body =
      conn
      |> get("/api/v1/operator/audit-entries?filter[partner]=#{acme.public_id}&page[size]=1")
      |> json_response(200)

    assert [%{"attributes" => %{"action" => "personal_token_created"}}] = body["data"]
    assert body["meta"]["total"] == 2
    assert body["links"]["first"] =~ acme.public_id
    assert entries(conn, "?filter[partner]=not-a-uuid") == []
    assert conn |> get("/api/v1/operator/audit-entries?filter[member]=x") |> json_response(400)
  end

  test "[BE_7_21] records an action with its change: when the entry fails, nothing changes",
       %{conn: conn, grace_conn: grace} do
    expect(EntryRecorderMock, :insert_entry, fn _entry -> raise "the audit log is down" end)

    enrolment =
      resource("members", %{
        "customerReference" => "C-1",
        "name" => "Ada",
        "email" => "ada.t28@example.com"
      })

    assert_raise RuntimeError, "the audit log is down", fn ->
      write(grace, :post, "/api/v1/members", enrolment)
    end

    body = conn |> get("/api/v1/operator/members") |> json_response(200)
    assert body["data"] == []
  end

  test "[BE_7_21] is for operators only", %{grace_conn: grace} do
    assert build_conn() |> get("/api/v1/operator/audit-entries") |> json_response(401)
    assert grace |> get("/api/v1/operator/audit-entries") |> json_response(403)
  end

  defp conn_label(conn) do
    body = conn |> get("/api/v1/me") |> json_response(200)
    body["data"]["attributes"]["email"]
  end

  test "[BE_7_23] records each action's details as they were when it occurred",
       %{conn: conn, grace_conn: grace} do
    enrolment =
      resource("members", %{
        "customerReference" => "C-1",
        "name" => "Ada",
        "email" => "ada.t28@example.com"
      })

    member = grace |> write(:post, "/api/v1/members", enrolment) |> json_response(201)
    member_id = member["data"]["id"]
    [wallet] = member["data"]["relationships"]["wallets"]["data"]
    earn = resource("transactions", %{"currency" => "ACME", "amount" => 50})

    earned =
      grace
      |> write(:post, "/api/v1/wallets/#{wallet["id"]}/earn", earn, "details-earn")
      |> json_response(201)

    reversal = resource("transactions", %{"reason" => "correction"})

    grace
    |> write(
      :post,
      "/api/v1/transactions/#{earned["data"]["id"]}/reversal",
      reversal,
      "details-reverse"
    )
    |> json_response(201)

    key =
      grace
      |> write(:post, "/api/v1/api-keys", resource("apiKeys", %{"name" => "POS"}))
      |> json_response(201)

    grace |> write(:delete, "/api/v1/api-keys/#{key["data"]["id"]}") |> json_response(200)

    token =
      grace
      |> write(:post, "/api/v1/me/tokens", resource("personalTokens", %{"name" => "CLI"}))
      |> json_response(201)

    assert grace
           |> write(:delete, "/api/v1/me/tokens/#{token["data"]["id"]}")
           |> Map.fetch!(:status) ==
             204

    onboarding =
      resource("partners", %{
        "name" => "Globex",
        "programName" => "Globex Miles",
        "currency" => "GLOB"
      })

    conn |> write(:post, "/api/v1/operator/partners", onboarding) |> json_response(201)

    details =
      conn |> entries() |> Enum.map(&{&1["attributes"]["action"], &1["attributes"]["details"]})

    ada = %{"id" => member_id, "email" => "ada.t28@example.com"}
    movement = %{"member" => ada, "currency" => "ACME", "program" => "Acme Points"}

    assert details == [
             {"partner_onboarded",
              %{"partner" => "Globex", "program" => "Globex Miles", "currency" => "GLOB"}},
             {"personal_token_revoked", %{"name" => "CLI"}},
             {"personal_token_created", %{"name" => "CLI"}},
             {"api_key_revoked", %{"name" => "POS"}},
             {"api_key_created", %{"name" => "POS"}},
             {"transaction_reversed",
              Map.merge(movement, %{
                "amount" => -50,
                "reversedTransactionId" => earned["data"]["id"]
              })},
             {"points_earned", Map.put(movement, "amount", 50)},
             {"member_enrolled", %{"member" => ada, "customerReference" => "C-1"}},
             {"personal_token_created", %{"name" => "tests"}},
             {"personal_token_created", %{"name" => "tests"}}
           ]
  end

  test "[BE_11_27] names the seed as the actor of its members, with its fixed id",
       %{conn: conn, acme: acme} do
    {:ok, enrolment} =
      Members.enrol(
        acme.public_id,
        %{customer_reference: "C-1", name: "Ada", email: "ada.t28@example.com"},
        Actor.seed()
      )

    member_id = enrolment.member.public_id

    assert [enrolled, _operator_token, _grace_token] = entries(conn)

    assert %{
             "action" => "member_enrolled",
             "actor" => %{
               "type" => "system",
               "id" => "92869ea7-2f98-4aed-b7d7-85811bb4b1ab",
               "label" => "seed"
             },
             "subject" => %{"type" => "members", "id" => ^member_id}
           } = enrolled["attributes"]
  end
end
