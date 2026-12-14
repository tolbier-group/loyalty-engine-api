defmodule LoyaltyEngineApi.Webhooks.ControllerTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import Ecto.Query, only: [from: 2]
  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Imports
  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Infrastructure.Repo
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore
  alias LoyaltyEngine.Webhooks.Event

  @media_type "application/vnd.api+json"
  @url "https://partner.example.com/webhooks"

  setup do
    for adapter <- [
          UserStore,
          TokenStore,
          ApiKeyStore,
          PartnerStore,
          MemberStore,
          EnrolmentMailer,
          WalletStore,
          LedgerStore,
          ProgramStore,
          EndpointStore,
          ImportStore
        ],
        do: stub_with_adapter(adapter)

    # A partner of its own: the demo partner's endpoint is shared by every test.
    {:ok, %{public_id: partner}} =
      Partners.register(%{name: "Hooks #{System.unique_integer([:positive])}"})

    currency = String.slice("H#{System.unique_integer([:positive])}", 0, 10)
    {:ok, _program} = Ledger.create_program(partner, %{name: "Hook Points", currency: currency})
    %{token: token} = user_token!("ada.t38@demo.example", partner_id: partner)
    %{token: operator} = user_token!("op.t38@demo.example", operator: true)

    %{partner: partner, currency: currency, token: token, operator: operator}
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

  defp put_endpoint(conn, attributes) do
    conn
    |> put_req_header("content-type", @media_type)
    |> put(
      ~p"/api/v1/webhook-endpoint",
      Jason.encode!(%{"data" => %{"type" => "webhookEndpoints", "attributes" => attributes}})
    )
  end

  defp api_key(token) do
    %{"data" => %{"attributes" => %{"key" => key}}} =
      token
      |> bearer()
      |> put_req_header("content-type", @media_type)
      |> post(
        ~p"/api/v1/api-keys",
        Jason.encode!(%{"data" => %{"type" => "apiKeys", "attributes" => %{"name" => "Shop"}}})
      )
      |> json_response(201, @media_type)

    key
  end

  defp earn(%{partner: partner, currency: currency}, key) do
    {:ok, enrolment} =
      Members.enrol(
        partner,
        %{customer_reference: key, name: "Ada", email: "#{key}@example.com"},
        LoyaltyEngine.TestActors.test_actor()
      )

    {:ok, %{entries: [wallet]}} = Ledger.list_wallets(partner, enrolment.member.public_id, %{})

    {:ok, transaction} =
      Ledger.earn_points(
        partner,
        %{
          wallet_id: wallet.public_id,
          currency: currency,
          amount: 100,
          idempotency_key: key
        },
        LoyaltyEngine.TestActors.user!()
      )

    transaction
  end

  defp json_response(conn, status, media_type) do
    assert conn.status == status
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [media_type]
    Jason.decode!(conn.resp_body)
  end

  defp audit_actions(partner) do
    {:ok, %{entries: entries}} = Audit.list_entries(%{}, %{partner_id: partner})
    Enum.map(entries, & &1.action)
  end

  describe "the endpoint" do
    test "[BE_8_3] rejects a URL that is not https", %{token: token} do
      conn = token |> bearer() |> put_endpoint(%{"url" => "http://partner.example.com"})

      assert [%{"code" => "invalid_format", "source" => %{"pointer" => "/data/attributes/url"}}] =
               json_response(conn, 422, @media_type)["errors"]
    end

    test "[BE_8_3] an operator manages the endpoint of the partner they name; an API key and a user without roles do not",
         %{token: token, operator: operator, partner: partner} do
      demo = fn conn -> put_req_header(conn, "x-partner-id", partner) end

      assert operator
             |> bearer()
             |> demo.()
             |> put_endpoint(%{"url" => @url})
             |> json_response(200, @media_type)

      key = api_key(token)

      conn = key |> bearer() |> put_endpoint(%{"url" => @url})

      assert %{"errors" => [%{"code" => "api_key_not_allowed"}]} =
               json_response(conn, 403, @media_type)

      %{token: nobody} = user_token!("nobody.t38@demo.example", [])

      for conn <- [
            nobody |> bearer() |> get(~p"/api/v1/webhook-endpoint"),
            nobody |> bearer() |> put_endpoint(%{"url" => @url})
          ] do
        assert %{"errors" => [%{"code" => "partner_user_required"}]} =
                 json_response(conn, 403, @media_type)
      end
    end
  end

  describe "the events" do
    setup %{token: token} = ctx do
      token |> bearer() |> put_endpoint(%{"url" => @url}) |> json_response(200, @media_type)
      first = earn(ctx, "order-1")
      second = earn(ctx, "order-2")
      %{first: first, second: second}
    end

    test "[BE_8_3] shows an event with its payload and attempts", %{token: token, first: first} do
      event = Repo.one!(from(e in Event, where: e.transaction_id == ^first.public_id))

      Repo.insert!(%LoyaltyEngine.Webhooks.Attempt{
        event_id: event.id,
        number: 1,
        url: @url,
        status_code: 500,
        duration_ms: 12
      })

      shown =
        token
        |> bearer()
        |> get(~p"/api/v1/webhook-events/#{event.public_id}")
        |> json_response(200, @media_type)

      assert %{"payload" => payload, "attempts" => [attempt]} = shown["data"]["attributes"]
      assert payload["id"] == event.public_id
      assert payload["data"]["id"] == first.public_id

      assert %{
               "number" => 1,
               "url" => @url,
               "statusCode" => 500,
               "error" => nil,
               "durationMs" => 12
             } =
               attempt

      assert is_binary(attempt["attemptedAt"])
    end

    test "[BE_8_3] redelivers a failed event only, and another partner's events are unreachable",
         %{token: token, first: first, partner: partner} do
      event = Repo.one!(from(e in Event, where: e.transaction_id == ^first.public_id))
      path = ~p"/api/v1/webhook-events/#{event.public_id}/redelivery"

      conn = token |> bearer() |> post(path)
      assert %{"errors" => [%{"code" => "not_failed"}]} = json_response(conn, 409, @media_type)

      Repo.update_all(from(e in Event, where: e.id == ^event.id), set: [status: :failed])

      redelivered = token |> bearer() |> post(path) |> json_response(202, @media_type)
      assert redelivered["data"]["attributes"]["status"] == "pending"
      assert :webhook_event_redelivered in audit_actions(partner)

      {:ok, other} = Partners.register(%{name: "Other Hooks Inc"})
      %{token: other_token} = user_token!("grace.t38@other.example", partner_id: other.public_id)

      for conn <- [
            other_token |> bearer() |> get(~p"/api/v1/webhook-events/#{event.public_id}"),
            other_token |> bearer() |> post(path)
          ] do
        assert %{"errors" => [%{"code" => "not_found"}]} = json_response(conn, 404, @media_type)
      end

      assert %{"data" => []} =
               other_token
               |> bearer()
               |> get(~p"/api/v1/webhook-events")
               |> json_response(200, @media_type)
    end

    test "[BE_10_6] lists the partner's events newest first, with an API key too",
         %{token: token, second: second} do
      key = api_key(token)

      listed =
        key
        |> bearer()
        |> get(~p"/api/v1/webhook-events?page[size]=1")
        |> json_response(200, @media_type)

      assert [%{"type" => "webhookEvents", "id" => "evt_" <> _, "attributes" => attributes}] =
               listed["data"]

      assert %{
               "eventType" => "transaction.earned",
               "status" => "pending",
               "transactionId" => transaction_id,
               "importId" => nil
             } = attributes

      assert transaction_id == second.public_id
      assert listed["meta"] == %{"total" => 2}
      assert listed["links"]["next"] =~ "page[number]=2"
    end

    test "[BE_10_6] shows the event of a completed import", %{token: token, partner: partner} do
      %{user: user} = user_token!("importer.t38@demo.example", partner_id: partner)
      file = ~s({"record":"customer","customerReference":"C-1"})
      {:ok, rows} = Imports.read_file(file)

      {:ok, import} =
        Imports.accept_file(partner, rows, {:user, user.public_id, "ada@example.com"})

      :ok = Webhooks.record_import(import)

      assert %{"data" => [%{"attributes" => attributes, "id" => id} | _older]} =
               token
               |> bearer()
               |> get(~p"/api/v1/webhook-events")
               |> json_response(200, @media_type)

      assert %{"eventType" => "import.completed", "transactionId" => nil} = attributes
      assert attributes["importId"] == import.public_id

      assert %{"data" => %{"attributes" => %{"payload" => payload}}} =
               token
               |> bearer()
               |> get(~p"/api/v1/webhook-events/#{id}")
               |> json_response(200, @media_type)

      assert %{"type" => "import.completed", "data" => %{"totalRows" => 1}} = payload
    end
  end

  describe "the demo receiver" do
    test "[BE_8_5] rotates the secret, shown once, of the demo receiver's endpoint too",
         %{token: token, partner: partner} do
      secrets =
        for _rotation <- 1..2 do
          rotated =
            token
            |> bearer()
            |> post(~p"/api/v1/webhook-endpoint/secret-rotation")
            |> json_response(200, @media_type)

          assert rotated["data"]["attributes"]["demoReceiver"]
          assert "whsec_" <> _ = rotated["data"]["attributes"]["secret"]
        end

      assert Enum.uniq(secrets) == secrets
      assert Enum.count(audit_actions(partner), &(&1 == :webhook_secret_rotated)) == 2
    end

    test "[BE_8_7] a registered partner has the demo receiver, enabled, without showing its secret",
         %{token: token, partner: partner} do
      shown =
        token |> bearer() |> get(~p"/api/v1/webhook-endpoint") |> json_response(200, @media_type)

      assert %{"type" => "webhookEndpoints", "id" => ^partner, "attributes" => attributes} =
               shown["data"]

      assert %{"enabled" => true, "demoReceiver" => true, "url" => url} = attributes
      assert url =~ "/api/demo/webhook-receiver/#{partner}"
      refute Map.has_key?(attributes, "secret")
    end

    test "[BE_8_7] a partner user sets its own URL, which never shows the secret, and switches back to the demo receiver",
         %{token: token, partner: partner} do
      %{"data" => %{"attributes" => %{"secret" => secret}}} =
        token
        |> bearer()
        |> post(~p"/api/v1/webhook-endpoint/secret-rotation")
        |> json_response(200, @media_type)

      own =
        token |> bearer() |> put_endpoint(%{"url" => @url}) |> json_response(200, @media_type)

      assert %{"url" => @url, "enabled" => true, "demoReceiver" => false} =
               own["data"]["attributes"]

      refute Map.has_key?(own["data"]["attributes"], "secret")

      updated =
        token
        |> bearer()
        |> put_endpoint(%{"url" => @url <> "/v2", "enabled" => false})
        |> json_response(200, @media_type)

      assert %{"url" => @url <> "/v2", "enabled" => false} = updated["data"]["attributes"]
      refute Map.has_key?(updated["data"]["attributes"], "secret")

      demo =
        token
        |> bearer()
        |> put_endpoint(%{"demoReceiver" => true, "enabled" => true})
        |> json_response(200, @media_type)

      assert %{"demoReceiver" => true, "enabled" => true} = demo["data"]["attributes"]

      shown = token |> bearer() |> get(~p"/api/v1/webhook-endpoint")

      refute shown
             |> json_response(200, @media_type)
             |> Jason.encode!()
             |> String.contains?(secret)

      # The oldest entry is the setup's token (D57).
      assert audit_actions(partner) ==
               List.duplicate(:webhook_endpoint_set, 3) ++
                 [:webhook_secret_rotated, :personal_token_created]
    end

    test "[BE_8_25] sets the share of deliveries the demo receiver fails, from 0 to 100",
         %{token: token} do
      failing =
        token
        |> bearer()
        |> put_endpoint(%{"demoReceiver" => true, "demoFailureRate" => 30})
        |> json_response(200, @media_type)

      assert %{"demoReceiver" => true, "demoFailureRate" => 30, "url" => url} =
               failing["data"]["attributes"]

      assert url =~ ~r{/api/demo/webhook-receiver/[^?]+\?fail=503&rate=30$}

      assert %{"errors" => [error]} =
               token
               |> bearer()
               |> put_endpoint(%{"demoReceiver" => true, "demoFailureRate" => 101})
               |> json_response(422, @media_type)

      assert %{"code" => "invalid_format", "source" => %{"pointer" => pointer}} = error
      assert pointer == "/data/attributes/demoFailureRate"

      own =
        token |> bearer() |> put_endpoint(%{"url" => @url}) |> json_response(200, @media_type)

      assert %{"demoReceiver" => false, "demoFailureRate" => 0} = own["data"]["attributes"]
    end
  end
end
