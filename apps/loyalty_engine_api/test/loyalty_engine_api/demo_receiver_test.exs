defmodule LoyaltyEngineApi.DemoReceiverTest do
  use LoyaltyEngineApi.ConnCase, async: true

  @moduletag :http

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Identity.Adapters.Ecto.ApiKeyStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.TokenStore
  alias LoyaltyEngine.Identity.Adapters.Ecto.UserStore
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngine.Webhooks.Signature
  alias LoyaltyEngineApi.DemoReceiver.Inbox

  @media_type "application/vnd.api+json"

  setup do
    for adapter <- [PartnerStore, UserStore, TokenStore, ApiKeyStore],
        do: stub_with_adapter(adapter)

    {:ok, partner} = Partners.register(%{name: "Receiver Inc"})
    {:ok, endpoint} = Webhooks.fetch_endpoint(partner.public_id)
    token = token!("ada.t23@receiver.example", partner_id: partner.public_id)
    %{partner: partner.public_id, secret: endpoint.secret, token: token}
  end

  defp token!(email, attrs) do
    {:ok, user} = Identity.register_user(Map.new([{:email, email} | attrs]))

    {:ok, %{secret: secret}} =
      Identity.create_personal_token(
        user,
        %{name: "tests"},
        LoyaltyEngine.TestActors.test_actor()
      )

    secret
  end

  defp bearer(secret), do: put_req_header(build_conn(), "authorization", "Bearer " <> secret)

  defp body(id), do: Jason.encode!(%{id: id, type: "transaction.earned", data: %{}})

  defp deliver(ctx, id, opts \\ []) do
    body = body(id)
    secret = Keyword.get(opts, :secret, ctx.secret)
    headers = Signature.headers(secret, id, System.os_time(:second), body)

    headers
    |> Enum.reduce(build_conn(), fn {name, value}, conn -> put_req_header(conn, name, value) end)
    |> put_req_header("content-type", "application/json")
    |> post("/api/demo/webhook-receiver/#{ctx.partner}#{opts[:query]}", body)
  end

  # The deliveries the partner of the caller reads, as their attributes.
  defp received(conn) do
    conn = get(conn, ~p"/api/v1/demo-receiver/deliveries")
    assert conn.status == 200
    assert_documented(conn)
    assert get_resp_header(conn, "content-type") == [@media_type]

    for %{"type" => "demoDeliveries", "attributes" => attributes} <-
          Jason.decode!(conn.resp_body)["data"],
        do: attributes
  end

  test "[BE_8_5] fails every time without a number of times", ctx do
    assert Enum.map(1..2, fn _try -> deliver(ctx, "evt_1", query: "?fail=500").status end) ==
             [500, 500]
  end

  test "[BE_8_5] rejects a delivery for an unknown partner", ctx do
    assert deliver(%{ctx | partner: Ecto.UUID.generate()}, "evt_1").status == 404
    assert deliver(%{ctx | partner: "42"}, "evt_1").status == 404
  end

  test "[BE_8_8] accepts a delivery signed with the partner's secret and lists it to the partner",
       ctx do
    assert deliver(ctx, "evt_1").status == 204

    assert [
             %{
               "webhookId" => "evt_1",
               "eventType" => "transaction.earned",
               "verified" => true,
               "answeredWith" => 204,
               "receivedAt" => _at,
               "payload" => %{"id" => "evt_1"}
             }
           ] = received(bearer(ctx.token))
  end

  test "[BE_8_8] fails a chosen number of times per event, then accepts it", ctx do
    query = "?fail=503&times=2"

    assert Enum.map(1..3, fn _try -> deliver(ctx, "evt_1", query: query).status end) ==
             [503, 503, 204]

    assert deliver(ctx, "evt_2", query: query).status == 503

    assert Enum.map(received(bearer(ctx.token)), &{&1["webhookId"], &1["answeredWith"]}) == [
             {"evt_2", 503},
             {"evt_1", 204},
             {"evt_1", 503},
             {"evt_1", 503}
           ]
  end

  test "[BE_8_8] lists the deliveries only to the partner's users, API keys, and operators",
       ctx do
    assert deliver(ctx, "evt_1").status == 204

    %{"data" => %{"attributes" => %{"key" => key}}} =
      ctx.token
      |> bearer()
      |> put_req_header("content-type", @media_type)
      |> post(
        ~p"/api/v1/api-keys",
        Jason.encode!(%{"data" => %{"type" => "apiKeys", "attributes" => %{"name" => "Shop"}}})
      )
      |> then(&Jason.decode!(&1.resp_body))

    operator = token!("op.t23@receiver.example", operator: true)

    assert [%{"webhookId" => "evt_1"}] = received(bearer(key))

    assert [%{"webhookId" => "evt_1"}] =
             operator |> bearer() |> put_req_header("x-partner-id", ctx.partner) |> received()

    {:ok, other} = Partners.register(%{name: "Other Receiver Inc"})
    other_token = token!("bob.t23@other.example", partner_id: other.public_id)
    assert received(bearer(other_token)) == []

    assert get(build_conn(), ~p"/api/v1/demo-receiver/deliveries").status == 401
    assert get(build_conn(), "/api/demo/webhook-receiver/#{ctx.partner}").status == 405
  end

  test "[BE_8_10] answers 413 to a body over its limit, without keeping it", ctx do
    body =
      Jason.encode!(%{
        id: "evt_big",
        type: "transaction.earned",
        pad: String.duplicate("x", 1_000_001)
      })

    headers = Signature.headers(ctx.secret, "evt_big", System.os_time(:second), body)

    conn =
      headers
      |> Enum.reduce(build_conn(), fn {name, value}, conn -> put_req_header(conn, name, value) end)
      |> put_req_header("content-type", "application/json")
      |> post("/api/demo/webhook-receiver/#{ctx.partner}", body)

    assert conn.status == 413
    assert received(bearer(ctx.token)) == []
  end

  test "[BE_8_10] counts the arrivals of an event only for a failure chosen with times", ctx do
    assert deliver(ctx, "evt_1").status == 204
    assert deliver(ctx, "evt_2", query: "?fail=503").status == 503
    assert deliver(ctx, "evt_3", query: "?fail=503&times=1").status == 503

    arrivals = :sys.get_state(Inbox).arrivals
    refute Map.has_key?(arrivals, {ctx.partner, "evt_1"})
    refute Map.has_key?(arrivals, {ctx.partner, "evt_2"})
    assert Map.has_key?(arrivals, {ctx.partner, "evt_3"})
  end

  test "[BE_8_25] fails the chosen percentage of the deliveries at random", ctx do
    statuses = fn rate ->
      for n <- 1..100,
          do: deliver(ctx, "evt_#{rate}_#{n}", query: "?fail=503&rate=#{rate}").status
    end

    assert Enum.uniq(statuses.(0)) == [204]
    assert Enum.uniq(statuses.(100)) == [503]

    # The receiver draws in the test's process, so a seed fixes the draws.
    :rand.seed(:exsss, {1, 2, 3})
    failures = statuses.(30) |> Enum.count(&(&1 == 503))
    assert failures in 15..45
  end

  test "[BE_11_17] rejects a forged delivery without keeping it, and keeps a signed one",
       ctx do
    other = "whsec_" <> Base.encode64(:binary.copy(<<7>>, 32))
    assert deliver(ctx, "evt_forged", secret: other).status == 401
    assert received(bearer(ctx.token)) == []

    assert deliver(ctx, "evt_signed").status == 204

    assert [%{"webhookId" => "evt_signed", "verified" => true, "answeredWith" => 204}] =
             received(bearer(ctx.token))
  end
end
