defmodule LoyaltyEngineApi.Imports.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Imports
  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.SqlConstraints

  @media_type "application/vnd.api+json"

  @file_content """
  {"record":"customer","customerReference":"C-1","name":"Ada","email":"ada.t24@example.com"}
  {"record":"operation","customerReference":"C-1","operationId":"op-1","type":"earn","currency":"PRM","amount":50}
  """

  setup do
    for adapter <- [UserStore, TokenStore, ApiKeyStore, PartnerStore, ImportStore],
        do: stub_with_adapter(adapter)

    {:ok, %{public_id: partner}} =
      Partners.register(%{name: "Imports #{System.unique_integer([:positive])}"})

    {:ok, user} = Identity.register_user(%{email: "ada.t24@imports.example", partner_id: partner})

    {:ok, %{secret: token}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    %{partner: partner, user: user, token: token}
  end

  defp bearer(secret), do: put_req_header(build_conn(), "authorization", "Bearer " <> secret)

  defp upload(conn, content, content_type \\ "application/jsonl") do
    conn |> put_req_header("content-type", content_type) |> post(~p"/api/v1/imports", content)
  end

  defp document(conn, status) do
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [@media_type]
    conn |> response(status) |> Jason.decode!()
  end

  defp error(conn, status) do
    assert %{"errors" => [error]} = document(conn, status)
    error
  end

  defp stored_import(id), do: Repo.get_by!(Import, public_id: id)

  test "[BE_10_2] a partner user's file answers 202 and leaves its rows pending", context do
    conn = context.token |> bearer() |> upload(@file_content)

    assert %{
             "data" => %{
               "type" => "imports",
               "id" => id,
               "attributes" => %{
                 "status" => "processing",
                 "totalRows" => 2,
                 "insertedAt" => _inserted_at
               }
             }
           } = document(conn, 202)

    %{partner: partner, user: %{public_id: user_id}} = context
    assert %Import{partner_id: ^partner, acted_by_user_id: ^user_id} = stored_import(id)
    assert [%Row{status: :pending}, %Row{status: :pending}] = Repo.all(Row)
  end

  test "[BE_10_2] an API key uploads a file for its partner", %{partner: partner, user: user} do
    {:ok, %{api_key: api_key, secret: secret}} =
      Identity.create_api_key(
        user,
        partner,
        %{name: "shop"},
        LoyaltyEngine.TestActors.test_actor()
      )

    key_id = api_key.public_id

    assert %{"data" => %{"id" => id}} =
             secret |> bearer() |> upload(@file_content) |> document(202)

    assert %Import{partner_id: ^partner, acted_by_api_key_id: ^key_id} = stored_import(id)
  end

  test "[BE_10_2] an operator uploads a file for the partner they name", %{partner: partner} do
    {:ok, operator} = Identity.register_user(%{email: "op.t24@imports.example", operator: true})

    {:ok, %{secret: token}} =
      Identity.create_personal_token(
        operator,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    assert %{"code" => "partner_required"} =
             token |> bearer() |> upload(@file_content) |> error(400)

    assert %{"data" => %{"id" => id}} =
             token
             |> bearer()
             |> put_req_header("x-partner-id", partner)
             |> upload(@file_content)
             |> document(202)

    assert %Import{partner_id: ^partner} = stored_import(id)
  end

  test "[BE_10_2] requires credentials" do
    assert build_conn() |> upload(@file_content) |> document(401)
  end

  test "[BE_10_2] records the upload in the audit log", %{partner: partner, token: token} do
    assert %{"data" => %{"id" => id}} =
             token |> bearer() |> upload(@file_content) |> document(202)

    # The oldest entry is the setup's token (D57).
    assert {:ok, %{entries: [entry, _token]}} = Audit.list_entries(%{}, %{partner_id: partner})

    assert %{action: :import_created, subject_type: :import, subject_id: ^id} = entry
    assert entry.details == %{"total_rows" => 2}
  end

  test "[BE_10_2] rejects an invalid line, naming it, and stores nothing", context do
    content = @file_content <> ~s({"record":"customer","customerReference":"C-2"})

    assert %{"code" => "customer_after_operation", "detail" => "line 3: " <> _detail} =
             context.token |> bearer() |> upload(content) |> error(422)

    assert Repo.aggregate(Import, :count) == 0

    assert {:ok, %{entries: [%{action: :personal_token_created}]}} =
             Audit.list_entries(%{}, %{partner_id: context.partner})
  end

  test "[BE_10_2] names each reason to reject a file", %{token: token} do
    for {content, code} <- [
          {"", "empty_file"},
          {"{", "invalid_json"},
          {"{}", "unknown_record"},
          {~s({"record":"customer"}), "invalid_field"}
        ] do
      assert %{"code" => ^code} = token |> bearer() |> upload(content) |> error(422)
    end
  end

  test "[BE_10_2] answers 413 to a file over 10 MB or 50,000 lines", %{token: token} do
    too_large = String.duplicate(" ", Imports.max_bytes() + 1)
    assert %{"code" => "file_too_large"} = token |> bearer() |> upload(too_large) |> error(413)

    customer = ~s({"record":"customer","customerReference":"C-1"}\n)
    too_long = String.duplicate(customer, 50_001)
    assert %{"code" => "too_many_lines"} = token |> bearer() |> upload(too_long) |> error(413)
  end

  test "[BE_10_2] takes only JSON Lines, which no other route takes", %{token: token} do
    assert token |> bearer() |> upload(@file_content, @media_type) |> response(415)

    assert token
           |> bearer()
           |> put_req_header("content-type", "application/jsonl")
           |> post(~p"/api/v1/members", @file_content)
           |> response(415)
  end

  test "[BE_10_2] rejects query parameters", %{token: token} do
    assert token
           |> bearer()
           |> put_req_header("content-type", "application/jsonl")
           |> post("/api/v1/imports?name=x", @file_content)
           |> document(400)
  end

  test "[BE_10_10] opens no transaction for a file it rejects", %{token: token} do
    transactions = fn content, status ->
      test = self()
      handler = {__MODULE__, make_ref()}

      :telemetry.attach(
        handler,
        [:loyalty_engine, :infrastructure, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if self() == test, do: send(test, {:query, query})
        end,
        nil
      )

      assert token |> bearer() |> upload(content) |> document(status)
      :telemetry.detach(handler)
      Enum.count(queries(), &(&1 == "begin"))
    end

    assert transactions.(@file_content, 202) == 1
    assert transactions.(@file_content <> "{", 422) == 0
  end

  defp queries do
    receive do
      {:query, query} -> [query | queries()]
    after
      0 -> []
    end
  end

  describe "the partner's imports" do
    setup %{token: token} do
      assert %{"data" => %{"id" => id}} =
               token |> bearer() |> upload(@file_content) |> document(202)

      {:ok, %{public_id: other_partner}} =
        Partners.register(%{name: "Imports #{System.unique_integer([:positive])}"})

      {:ok, other} =
        Identity.register_user(%{email: "eve.t24@imports.example", partner_id: other_partner})

      {:ok, %{secret: other_token}} =
        Identity.create_personal_token(
          other,
          %{name: "tests"},
          LoyaltyEngine.TestActors.test_actor()
        )

      %{id: id, other_token: other_token}
    end

    # Settles the import's customer, and then its operation as applied.
    defp settle_rows do
      {:ok, [customer]} = ImportStore.list_pending(10, [])
      {:ok, _completed} = ImportStore.settle([{customer, :applied}])

      key = "imports-#{System.unique_integer([:positive])}"
      SqlConstraints.insert_transaction!(key)

      %{rows: [[transaction_id]]} =
        Repo.query!("SELECT public_id FROM ledger.transactions WHERE idempotency_key = $1", [key])

      transaction_id = Ecto.UUID.load!(transaction_id)
      {:ok, [operation]} = ImportStore.list_pending(10, [])
      {:ok, _completed} = ImportStore.settle([{operation, {:applied, transaction_id}}])
      transaction_id
    end

    test "[BE_10_5] a partner sees its own imports and not another's", context do
      %{id: id, token: token, other_token: other_token} = context

      assert %{"data" => [%{"type" => "imports", "id" => ^id}], "meta" => %{"total" => 1}} =
               token |> bearer() |> get(~p"/api/v1/imports") |> document(200)

      assert %{"data" => %{"id" => ^id}} =
               token |> bearer() |> get(~p"/api/v1/imports/#{id}") |> document(200)

      assert %{"data" => [], "meta" => %{"total" => 0}} =
               other_token |> bearer() |> get(~p"/api/v1/imports") |> document(200)

      for path <- [~p"/api/v1/imports/#{id}", ~p"/api/v1/imports/#{id}/rows"] do
        assert other_token |> bearer() |> get(path) |> document(404)
        assert build_conn() |> get(path) |> document(401)
      end

      assert build_conn() |> get(~p"/api/v1/imports") |> document(401)
    end

    test "[BE_10_5] lists the imports newest first, a page at a time, with an API key too",
         context do
      %{id: id, partner: partner, user: user, token: token} = context

      %{"data" => %{"id" => newest}} =
        token |> bearer() |> upload(@file_content) |> document(202)

      {:ok, %{secret: secret}} =
        Identity.create_api_key(
          user,
          partner,
          %{name: "shop"},
          LoyaltyEngine.TestActors.test_actor()
        )

      assert %{"data" => [%{"id" => ^newest}], "links" => links, "meta" => %{"total" => 2}} =
               secret |> bearer() |> get(~p"/api/v1/imports?page[size]=1") |> document(200)

      assert %{"data" => [%{"id" => ^id}], "links" => %{"next" => nil}} =
               secret |> bearer() |> get(links["next"]) |> document(200)
    end

    test "[BE_10_5] shows the progress of an import until it is completed", context do
      %{id: id, token: token} = context
      show = fn -> token |> bearer() |> get(~p"/api/v1/imports/#{id}") |> document(200) end

      assert %{
               "status" => "processing",
               "totalRows" => 2,
               "pendingRows" => 2,
               "appliedRows" => 0,
               "failedRows" => 0
             } = show.()["data"]["attributes"]

      {:ok, [customer]} = ImportStore.list_pending(10, [])
      {:ok, _completed} = ImportStore.settle([{customer, :applied}])
      {:ok, [operation]} = ImportStore.list_pending(10, [])

      assert %{"status" => "processing", "pendingRows" => 1, "appliedRows" => 1} =
               show.()["data"]["attributes"]

      {:ok, _completed} = ImportStore.settle([{operation, {:failed, "program_not_found"}}])

      assert %{
               "status" => "completed",
               "pendingRows" => 0,
               "appliedRows" => 1,
               "failedRows" => 1
             } = show.()["data"]["attributes"]
    end

    test "[BE_10_5] shows what each row did, with an applied operation's transaction", context do
      %{id: id, token: token} = context
      transaction_id = settle_rows()

      assert %{"data" => [customer, operation], "meta" => %{"total" => 2}} =
               token |> bearer() |> get(~p"/api/v1/imports/#{id}/rows") |> document(200)

      assert customer == %{
               "type" => "importRows",
               "id" => "#{id}:1",
               "attributes" => %{
                 "line" => 1,
                 "record" => "customer",
                 "customerReference" => "C-1",
                 "data" => %{"name" => "Ada", "email" => "ada.t24@example.com"},
                 "status" => "applied",
                 "reason" => nil,
                 "transactionId" => nil
               }
             }

      assert operation["id"] == "#{id}:2"

      assert operation["attributes"] == %{
               "line" => 2,
               "record" => "operation",
               "customerReference" => "C-1",
               "data" => %{
                 "operationId" => "op-1",
                 "type" => "earn",
                 "currency" => "PRM",
                 "amount" => 50,
                 "externalReference" => nil
               },
               "status" => "applied",
               "reason" => nil,
               "transactionId" => transaction_id
             }
    end

    test "[BE_10_5] lists the rows of a status, keeping it in the links", context do
      %{id: id, token: token} = context
      {:ok, [customer]} = ImportStore.list_pending(10, [])
      {:ok, _completed} = ImportStore.settle([{customer, {:failed, "email_mismatch"}}])

      rows = fn status ->
        token
        |> bearer()
        |> get("/api/v1/imports/#{id}/rows?filter[status]=#{status}&page[size]=1")
        |> document(200)
      end

      assert %{
               "data" => [%{"attributes" => %{"line" => 1, "reason" => "email_mismatch"}}],
               "links" => %{"first" => first},
               "meta" => %{"total" => 1}
             } = rows.("failed")

      assert first ==
               "/api/v1/imports/#{id}/rows?filter[status]=failed&page[number]=1&page[size]=1"

      assert %{"data" => [%{"attributes" => %{"line" => 2}}]} = rows.("pending")
      assert %{"data" => []} = rows.("applied")
    end

    test "[BE_10_5] rejects an invalid page, filter, or id", %{id: id, token: token} do
      for path <- [
            "/api/v1/imports?page[size]=0",
            "/api/v1/imports?filter[status]=completed",
            "/api/v1/imports/#{id}?page[size]=1",
            "/api/v1/imports/#{id}/rows?page[number]=0",
            "/api/v1/imports/#{id}/rows?filter[status]=lost",
            "/api/v1/imports/#{id}/rows?filter[line]=1"
          ] do
        assert token |> bearer() |> get(path) |> document(400)
      end

      for path <- ["/api/v1/imports/x", "/api/v1/imports/x/rows"] do
        assert token |> bearer() |> get(path) |> document(404)
      end
    end
  end

  test "[BE_10_15] answers 422 to a line that is too long, naming it", %{token: token} do
    content = @file_content <> String.duplicate("x", Imports.max_line_bytes() + 1)

    assert %{"code" => "line_too_long", "detail" => "line 3: it is over 10000 bytes"} =
             token |> bearer() |> upload(content) |> error(422)
  end

  # An answer on the connection as it was before the body was read makes the
  # server read it again, and so take the next request of a client for it.
  test "[BE_10_15] a rejected file's body is read once", %{token: token} do
    too_large = String.duplicate(" ", Imports.max_bytes() + 1)

    for {content, status, left} <- [{"{", 422, ""}, {"", 422, ""}, {too_large, 413, " "}] do
      conn = token |> bearer() |> upload(content)

      assert conn.status == status
      assert {:ok, ^left, _conn} = Plug.Conn.read_body(conn)
    end
  end
end
