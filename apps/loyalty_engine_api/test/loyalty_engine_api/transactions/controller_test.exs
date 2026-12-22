defmodule LoyaltyEngineApi.Transactions.ControllerTest do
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
    stub_with_adapter(LedgerStore)

    %{wallet_id: wallet_id} = enrol_member!(%{name: "Ada", email: "ada.t35@example.com"})
    %{wallet_id: wallet_id}
  end

  setup :sign_in_operator

  defp movement(attributes) do
    %{"data" => %{"type" => "transactions", "attributes" => attributes}}
  end

  defp post_action(conn, path, document, key) do
    conn
    |> put_req_header("content-type", @media_type)
    |> then(&if key, do: put_req_header(&1, "idempotency-key", key), else: &1)
    |> post(path, Jason.encode!(document))
  end

  defp earn(conn, wallet_id, attributes \\ %{}, key \\ "order-42") do
    attributes = Map.merge(%{"currency" => "DEMO", "amount" => 100}, attributes)
    post_action(conn, "/api/v1/wallets/#{wallet_id}/earn", movement(attributes), key)
  end

  defp redeem(conn, wallet_id, amount, key) do
    document = movement(%{"currency" => "DEMO", "amount" => amount})
    post_action(conn, "/api/v1/wallets/#{wallet_id}/redeem", document, key)
  end

  defp reverse(conn, transaction_id, attributes, key) do
    post_action(
      conn,
      "/api/v1/transactions/#{transaction_id}/reversal",
      movement(attributes),
      key
    )
  end

  defp error_codes(conn, status) do
    conn |> json_response(status, @media_type) |> Map.fetch!("errors") |> Enum.map(& &1["code"])
  end

  describe "POST /api/v1/wallets/:id/earn" do
    test "[BE_7_3] returns 201 with the transaction, its location, and the new balance",
         %{conn: conn, wallet_id: wallet_id} do
      conn = earn(conn, wallet_id, %{"externalReference" => "receipt-7"})

      assert %{
               "data" => %{
                 "type" => "transactions",
                 "id" => id,
                 "attributes" => %{
                   "kind" => "earn",
                   "reason" => nil,
                   "externalReference" => "receipt-7",
                   "insertedAt" => _inserted_at,
                   "entries" => entries
                 },
                 "relationships" => %{
                   "accounts" => %{"data" => [%{"type" => "accounts", "id" => account_id}]},
                   "reverses" => %{"data" => nil}
                 },
                 "links" => %{"self" => self}
               },
               "included" => [
                 %{
                   "type" => "accounts",
                   "id" => account_id,
                   "attributes" => %{"currency" => "DEMO", "balance" => 100},
                   "relationships" => %{"wallet" => %{"data" => %{"id" => ^wallet_id}}}
                 }
               ]
             } = json_response(conn, 201, @media_type)

      assert self == "/api/v1/transactions/#{id}"
      assert get_resp_header(conn, "location") == [self]

      assert Enum.sort_by(entries, & &1["amount"]) == [
               %{
                 "account" => Enum.find(entries, &(&1["amount"] < 0))["account"],
                 "currency" => "DEMO",
                 "amount" => -100
               },
               %{"account" => account_id, "currency" => "DEMO", "amount" => 100}
             ]
    end

    test "[BE_7_3] answers a retry as the first attempt, without earning twice",
         %{conn: conn, wallet_id: wallet_id} do
      first = earn(conn, wallet_id)
      retry = earn(conn, wallet_id)

      assert json_response(retry, 201, @media_type)["data"]["id"] ==
               json_response(first, 201, @media_type)["data"]["id"]

      assert get_resp_header(retry, "location") == get_resp_header(first, "location")

      assert [%{"attributes" => %{"balance" => 100}}] =
               json_response(retry, 201, @media_type)["included"]
    end

    test "[BE_7_3] rejects a key reused for another request", %{conn: conn, wallet_id: wallet_id} do
      earn(conn, wallet_id)
      conn = earn(conn, wallet_id, %{"amount" => 50})

      assert error_codes(conn, 422) == ["idempotency_key_reused"]
    end

    test "[BE_7_3] requires a valid Idempotency-Key header", %{conn: conn, wallet_id: wallet_id} do
      assert [
               %{
                 "code" => "idempotency_key_missing",
                 "source" => %{"header" => "Idempotency-Key"}
               }
             ] =
               earn(conn, wallet_id, %{}, nil)
               |> json_response(400, @media_type)
               |> Map.fetch!("errors")

      assert error_codes(earn(conn, wallet_id, %{}, "é"), 400) ==
               ["invalid_idempotency_key"]
    end

    test "[BE_7_3] rejects invalid attributes with a pointer to each",
         %{conn: conn, wallet_id: wallet_id} do
      conn = earn(conn, wallet_id, %{"amount" => 0, "currency" => nil})
      errors = json_response(conn, 422, @media_type)["errors"]

      assert Enum.sort(Enum.map(errors, &{&1["code"], &1["source"]["pointer"]})) == [
               {"not_positive", "/data/attributes/amount"},
               {"required", "/data/attributes/currency"}
             ]
    end

    test "[BE_7_3] rejects an unknown currency", %{conn: conn, wallet_id: wallet_id} do
      assert [
               %{
                 "code" => "unknown_currency",
                 "source" => %{"pointer" => "/data/attributes/currency"}
               }
             ] =
               earn(conn, wallet_id, %{"currency" => "NOPE"})
               |> json_response(422, @media_type)
               |> Map.fetch!("errors")
    end

    for wallet_id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] returns 404 for the unknown wallet #{wallet_id}", %{conn: conn} do
        assert error_codes(earn(conn, unquote(wallet_id)), 404) == ["not_found"]
      end
    end

    test "[BE_7_3] rejects a document of another type or with an id",
         %{conn: conn, wallet_id: wallet_id} do
      path = "/api/v1/wallets/#{wallet_id}/earn"
      wrong_type = %{"data" => %{"type" => "members", "attributes" => %{}}}
      with_id = %{"data" => %{"type" => "transactions", "id" => "x", "attributes" => %{}}}

      assert error_codes(post_action(conn, path, wrong_type, "k"), 409) == ["conflict"]

      assert error_codes(post_action(conn, path, with_id, "k"), 403) == [
               "client_generated_id"
             ]

      assert error_codes(post_action(conn, path, %{}, "k"), 400) == ["bad_request"]
    end
  end

  describe "POST /api/v1/wallets/:id/redeem" do
    test "[BE_7_3] redeems and returns the lower balance", %{conn: conn, wallet_id: wallet_id} do
      earn(conn, wallet_id)
      conn = redeem(conn, wallet_id, 30, "discount-7")

      assert %{
               "data" => %{"attributes" => %{"kind" => "redeem"}},
               "included" => [%{"attributes" => %{"balance" => 70}}]
             } = json_response(conn, 201, @media_type)
    end

    test "[BE_7_3] rejects more points than the balance", %{conn: conn, wallet_id: wallet_id} do
      earn(conn, wallet_id)

      assert error_codes(redeem(conn, wallet_id, 101, "discount-7"), 422) ==
               ["insufficient_balance"]
    end
  end

  describe "POST /api/v1/transactions/:id/reversal" do
    setup %{conn: conn, wallet_id: wallet_id} do
      %{earn_id: json_response(earn(conn, wallet_id), 201, @media_type)["data"]["id"]}
    end

    test "[BE_7_3] reverses a transaction with a reason", %{conn: conn, earn_id: earn_id} do
      conn = reverse(conn, earn_id, %{"reason" => "refund"}, "undo-42")

      assert %{
               "data" => %{
                 "attributes" => %{"kind" => "reversal", "reason" => "refund"},
                 "relationships" => %{
                   "reverses" => %{"data" => %{"type" => "transactions", "id" => ^earn_id}}
                 }
               },
               "included" => [%{"attributes" => %{"balance" => 0}}]
             } = json_response(conn, 201, @media_type)
    end

    test "[BE_7_3] rejects a second reversal, a reversal of a reversal, and an unknown reason",
         %{conn: conn, earn_id: earn_id} do
      reversal = reverse(conn, earn_id, %{"reason" => "refund"}, "undo-1")
      reversal_id = json_response(reversal, 201, @media_type)["data"]["id"]

      assert error_codes(reverse(conn, earn_id, %{"reason" => "refund"}, "undo-2"), 422) ==
               ["already_reversed"]

      assert error_codes(reverse(conn, reversal_id, %{"reason" => "refund"}, "u3"), 422) ==
               ["not_reversible"]

      assert [
               %{
                 "code" => "unknown_reason",
                 "source" => %{"pointer" => "/data/attributes/reason"}
               }
             ] =
               reverse(conn, earn_id, %{"reason" => "whim"}, "u4")
               |> json_response(422, @media_type)
               |> Map.fetch!("errors")
    end

    test "[BE_7_3] rejects reversing an earn whose points were spent",
         %{conn: conn, earn_id: earn_id, wallet_id: wallet_id} do
      redeem(conn, wallet_id, 30, "discount-7")

      assert error_codes(reverse(conn, earn_id, %{"reason" => "refund"}, "undo"), 422) ==
               ["insufficient_balance"]
    end

    test "[BE_7_3] returns 404 for an unknown transaction", %{conn: conn} do
      conn = reverse(conn, Ecto.UUID.generate(), %{"reason" => "refund"}, "undo")
      assert error_codes(conn, 404) == ["not_found"]
    end
  end

  describe "GET /api/v1/transactions/:id" do
    test "[BE_7_3] returns the transaction at its location", %{conn: conn, wallet_id: wallet_id} do
      created = earn(conn, wallet_id)
      [location] = get_resp_header(created, "location")

      assert json_response(get(conn, location), 200, @media_type) ==
               json_response(created, 201, @media_type)
    end

    for id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] returns 404 for the unknown transaction #{id}", %{conn: conn} do
        assert error_codes(get(conn, "/api/v1/transactions/" <> unquote(id)), 404) == [
                 "not_found"
               ]
      end
    end
  end

  test "[BE_6_17] rejects a NUL character in the external reference with 422, not 500",
       %{conn: conn, wallet_id: wallet_id} do
    conn = earn(conn, wallet_id, %{"externalReference" => "receipt\u0000"})

    assert [%{"code" => "invalid_format", "source" => %{"pointer" => pointer}}] =
             json_response(conn, 422, @media_type)["errors"]

    assert pointer == "/data/attributes/externalReference"
  end

  test "[BE_7_3] rejects an amount above the business limit, storing nothing",
       %{conn: conn, wallet_id: wallet_id} do
    rejected = earn(conn, wallet_id, %{"amount" => 2 ** 63})

    assert [%{"code" => "too_large", "source" => %{"pointer" => "/data/attributes/amount"}}] =
             json_response(rejected, 422, @media_type)["errors"]

    assert json_response(
             get(conn, "/api/v1/wallets/#{wallet_id}/transactions"),
             200,
             @media_type
           )["meta"] == %{"total" => 0}
  end

  describe "GET /api/v1/wallets/:id/transactions" do
    setup %{conn: conn, wallet_id: wallet_id} do
      earn = json_response(earn(conn, wallet_id), 201, @media_type)["data"]["id"]
      redeem = json_response(redeem(conn, wallet_id, 30, "d-7"), 201, @media_type)
      %{ids: [redeem["data"]["id"], earn]}
    end

    test "[BE_7_3] lists the wallet's transactions newest first, with pagination",
         %{conn: conn, wallet_id: wallet_id, ids: ids} do
      path = "/api/v1/wallets/#{wallet_id}/transactions"
      document = json_response(get(conn, path), 200, @media_type)

      assert Enum.map(document["data"], & &1["id"]) == ids
      assert [%{"type" => "accounts", "attributes" => %{"balance" => 70}}] = document["included"]
      assert document["meta"] == %{"total" => 2}

      assert document["links"] == %{
               "first" => "#{path}?page[number]=1&page[size]=20",
               "prev" => nil,
               "next" => nil,
               "last" => "#{path}?page[number]=1&page[size]=20"
             }
    end

    test "[BE_7_3] returns the requested page", %{conn: conn, wallet_id: wallet_id, ids: ids} do
      conn = get(conn, "/api/v1/wallets/#{wallet_id}/transactions?page[number]=2&page[size]=1")

      assert %{"data" => [%{"id" => id}], "meta" => %{"total" => 2}} =
               json_response(conn, 200, @media_type)

      assert id == List.last(ids)
    end

    for id <- [Ecto.UUID.generate(), "42"] do
      test "[BE_7_3] returns 404 for the unknown wallet #{id}", %{conn: conn} do
        conn = get(conn, "/api/v1/wallets/" <> unquote(id) <> "/transactions")
        assert error_codes(conn, 404) == ["not_found"]
      end
    end

    for query <- ["page[size]=0", "sort=amount"] do
      test "[BE_7_3] returns 400 for #{query}", %{conn: conn, wallet_id: wallet_id} do
        conn = get(conn, "/api/v1/wallets/#{wallet_id}/transactions?" <> unquote(query))
        assert error_codes(conn, 400) == ["bad_request"]
      end
    end
  end

  describe "GET /api/v1/transactions" do
    for query <- ["page[size]=0", "sort=amount"] do
      test "[BE_7_26] returns 400 for #{query}", %{conn: conn} do
        conn = get(conn, "/api/v1/transactions?" <> unquote(query))
        assert error_codes(conn, 400) == ["bad_request"]
      end
    end

    test "[BE_7_27] lists the partner's transactions newest first, with their accounts, wallets, and members",
         %{conn: conn, wallet_id: wallet_id} do
      earn = json_response(earn(conn, wallet_id), 201, @media_type)["data"]["id"]
      redeem = json_response(redeem(conn, wallet_id, 30, "d-7"), 201, @media_type)["data"]["id"]
      path = "/api/v1/transactions"

      document =
        json_response(get(conn, path <> "?page[number]=1&page[size]=1"), 200, @media_type)

      assert [%{"id" => ^redeem}] = document["data"]
      assert document["meta"] == %{"total" => 2}

      included = Enum.group_by(document["included"], & &1["type"])
      assert [%{"attributes" => %{"balance" => 70}}] = included["accounts"]

      assert [%{"id" => ^wallet_id, "relationships" => %{"member" => %{"data" => member}}}] =
               included["wallets"]

      assert [
               %{
                 "id" => member_id,
                 "attributes" => %{"name" => "Ada", "customerReference" => reference}
               }
             ] =
               included["members"]

      assert member == %{"type" => "members", "id" => member_id} and is_binary(reference)

      assert document["links"] == %{
               "first" => "#{path}?page[number]=1&page[size]=1",
               "prev" => nil,
               "next" => "#{path}?page[number]=2&page[size]=1",
               "last" => "#{path}?page[number]=2&page[size]=1"
             }

      assert [%{"id" => ^earn}] =
               json_response(get(conn, path <> "?page[number]=2&page[size]=1"), 200, @media_type)[
                 "data"
               ]
    end
  end

  describe "POST /api/v1/wallets/:id/redeem retried with its Idempotency-Key" do
    setup %{conn: conn, wallet_id: wallet_id} do
      earn(conn, wallet_id)
      %{first: redeem(conn, wallet_id, 30, "discount-7")}
    end

    test "[BE_11_40] answers an exact retry as the first attempt, without redeeming twice",
         %{conn: conn, wallet_id: wallet_id, first: first} do
      retry = redeem(conn, wallet_id, 30, "discount-7")

      assert json_response(retry, 201, @media_type)["data"]["id"] ==
               json_response(first, 201, @media_type)["data"]["id"]

      assert get_resp_header(retry, "location") == get_resp_header(first, "location")

      assert [%{"attributes" => %{"balance" => 70}}] =
               json_response(retry, 201, @media_type)["included"]
    end

    test "[BE_11_40] rejects a retry with another amount, keeping the balance",
         %{conn: conn, wallet_id: wallet_id} do
      assert error_codes(redeem(conn, wallet_id, 40, "discount-7"), 422) ==
               ["idempotency_key_reused"]

      assert [%{"attributes" => %{"balance" => 70}}] =
               json_response(redeem(conn, wallet_id, 30, "discount-7"), 201, @media_type)[
                 "included"
               ]
    end
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end
end
