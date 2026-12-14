defmodule LoyaltyEngine.WebhooksTest do
  use LoyaltyEngine.DataCase, async: true
  use Oban.Testing, repo: LoyaltyEngine.Infrastructure.Repo, prefix: "oban"

  @moduletag :integration

  import LoyaltyEngine.PortDoubles, only: [stub_with_adapter: 1]
  import LoyaltyEngine.TestActors, only: [test_actor: 0]

  alias LoyaltyEngine.Audit.Adapters.Ecto.EntryStore
  alias LoyaltyEngine.Audit.Entry
  alias LoyaltyEngine.Bridges.LedgerMembers
  alias LoyaltyEngine.Bridges.MovementWebhooks
  alias LoyaltyEngine.Bridges.PartnerWebhooks
  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Infrastructure.Transaction
  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Ledger.Adapters.Ecto.LedgerStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.ProgramStore
  alias LoyaltyEngine.Ledger.Adapters.Ecto.WalletStore
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Members.Adapters.Ecto.MemberStore
  alias LoyaltyEngine.Members.Adapters.Swoosh.EnrolmentMailer
  alias LoyaltyEngine.Partners
  alias LoyaltyEngine.Partners.Adapters.Ecto.PartnerStore
  alias LoyaltyEngine.Partners.Partner
  alias LoyaltyEngine.SqlConstraints
  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EndpointStore
  alias LoyaltyEngine.Webhooks.Adapters.Ecto.EventStore
  alias LoyaltyEngine.Webhooks.Adapters.Oban.DeliveryWorker
  alias LoyaltyEngine.Webhooks.Adapters.Req.WebhookClient
  alias LoyaltyEngine.Webhooks.Attempt
  alias LoyaltyEngine.Webhooks.Endpoint
  alias LoyaltyEngine.Webhooks.Event
  alias LoyaltyEngine.Webhooks.FakeAddressResolver
  alias LoyaltyEngine.Webhooks.Signature

  @url "https://partner.example.com/webhooks"

  setup do
    for adapter <- [
          EntryStore,
          MemberStore,
          PartnerStore,
          EnrolmentMailer,
          WalletStore,
          LedgerStore,
          LedgerMembers,
          ProgramStore,
          MovementWebhooks,
          PartnerWebhooks,
          EndpointStore,
          EventStore,
          WebhookClient
        ],
        do: stub_with_adapter(adapter)

    # A partner of its own: the demo partner's endpoint is shared by every test.
    {:ok, %{public_id: partner}} =
      Partners.register(%{name: "Hooks #{System.unique_integer([:positive])}"})

    currency = "W#{System.unique_integer([:positive])}" |> String.slice(0, 10)
    {:ok, _program} = Ledger.create_program(partner, %{name: "Hooks Points", currency: currency})

    {:ok, enrolment} =
      Members.enrol(
        partner,
        %{
          customer_reference: "C-1",
          name: "Ada",
          email: "ada.t20@example.com"
        },
        LoyaltyEngine.TestActors.test_actor()
      )

    {:ok, %{entries: [wallet]}} = Ledger.list_wallets(partner, enrolment.member.public_id, %{})

    %{
      actor: LoyaltyEngine.TestActors.user!(),
      partner: partner,
      currency: currency,
      wallet: wallet.public_id,
      member: enrolment.member.public_id
    }
  end

  defp with_endpoint(%{partner: partner}) do
    {:ok, endpoint} = Webhooks.put_endpoint(partner, %{url: @url}, test_actor())
    %{endpoint: endpoint}
  end

  defp earn(ctx, key \\ "order-1", amount \\ 100) do
    Ledger.earn_points(
      ctx.partner,
      %{
        wallet_id: ctx.wallet,
        currency: ctx.currency,
        amount: amount,
        idempotency_key: key
      },
      ctx.actor
    )
  end

  defp public_address, do: FakeAddressResolver.public_address() |> :inet.ntoa() |> to_string()

  defp events, do: Repo.all(from e in Event, order_by: e.id)
  defp attempts, do: Repo.all(from a in Attempt, order_by: a.number)

  describe "recording the events" do
    setup :with_endpoint

    test "[BE_8_2] a confirmed earn records one event and enqueues its delivery, once for a retried request",
         ctx do
      {:ok, transaction} = earn(ctx)
      assert {:ok, %{public_id: replayed}} = earn(ctx)
      assert replayed == transaction.public_id

      assert [%Event{type: :"transaction.earned", status: :pending} = event] = events()
      assert event.transaction_id == transaction.public_id
      assert event.partner_id == ctx.partner
      assert "evt_" <> _uuid = event.public_id
      assert [_job] = all_enqueued(worker: DeliveryWorker)
      assert_enqueued(worker: DeliveryWorker, args: %{event_id: event.id}, queue: :webhooks)
    end

    test "[BE_8_2] each movement notifies with the type of its kind", ctx do
      {:ok, _earn} = earn(ctx)

      {:ok, redemption} =
        Ledger.redeem_points(
          ctx.partner,
          %{
            wallet_id: ctx.wallet,
            currency: ctx.currency,
            amount: 30,
            idempotency_key: "discount-1"
          },
          ctx.actor
        )

      {:ok, _reversal} =
        Ledger.reverse_transaction(
          ctx.partner,
          %{
            transaction_id: redemption.public_id,
            reason: "refund",
            idempotency_key: "undo-1"
          },
          ctx.actor
        )

      assert Enum.map(events(), & &1.type) ==
               [:"transaction.earned", :"transaction.redeemed", :"transaction.reversed"]

      assert length(all_enqueued(worker: DeliveryWorker)) == 3
    end

    test "[BE_8_2] the payload names the movement, its entries, and the member as the partner enrolled them",
         ctx do
      {:ok, transaction} = earn(ctx)
      [event] = events()

      assert %{
               "id" => event_id,
               "type" => "transaction.earned",
               "timestamp" => _time,
               "data" => %{
                 "id" => transaction_id,
                 "kind" => "earn",
                 "reverses" => nil,
                 "member" => %{"id" => member_id, "customerReference" => "C-1"},
                 "entries" => entries
               }
             } = Jason.decode!(event.payload)

      assert event_id == event.public_id
      assert transaction_id == transaction.public_id
      assert member_id == ctx.member
      assert entries |> Enum.map(& &1["amount"]) |> Enum.sort() == [-100, 100]
    end

    test "[BE_8_2] a rejected movement records and enqueues nothing", ctx do
      assert {:error, :insufficient_balance} =
               Ledger.redeem_points(
                 ctx.partner,
                 %{
                   wallet_id: ctx.wallet,
                   currency: ctx.currency,
                   amount: 30,
                   idempotency_key: "discount-1"
                 },
                 ctx.actor
               )

      assert events() == []
      refute_enqueued(worker: DeliveryWorker)
    end

    test "[BE_8_2] a movement rolled back with its transaction leaves no event or job", ctx do
      assert Transaction.run(fn ->
               {:ok, _transaction} = earn(ctx)
               {:error, :rolled_back}
             end) == {:error, :rolled_back}

      assert events() == []
      refute_enqueued(worker: DeliveryWorker)
    end
  end

  describe "delivering an event" do
    setup :with_endpoint

    setup ctx do
      {:ok, _transaction} = earn(ctx)
      [event] = events()
      %{event: event}
    end

    defp deliver(event, attempt \\ 1),
      do: perform_job(DeliveryWorker, %{event_id: event.id}, attempt: attempt)

    test "[BE_8_2] records a failed answer and leaves the event pending for a retry",
         %{event: event} do
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 500, "boom"))

      assert deliver(event) == {:error, {:status, 500}}

      assert [%Attempt{number: 1, status_code: 500, error: nil}] = attempts()
      assert Repo.reload!(event).status == :pending
    end

    test "[BE_8_2] records an attempt without a response, and marks the event failed after the last",
         %{event: event} do
      Req.Test.stub(WebhookClient, &Req.Test.transport_error(&1, :timeout))

      assert {:error, {:no_response, _message}} = deliver(event, 7)
      assert {:error, {:no_response, _message}} = deliver(event, 8)

      assert [%Attempt{number: 1, status_code: nil, error: error}, %Attempt{number: 2}] =
               attempts()

      assert error =~ "timeout"
      assert Repo.reload!(event).status == :failed
    end

    test "[BE_8_2] a delivered event is not posted again", %{event: event} do
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 200, "ok"))
      assert deliver(event) == :ok

      Req.Test.stub(WebhookClient, fn _conn -> flunk("posted twice") end)
      assert deliver(event) == :ok
      assert length(attempts()) == 1
    end

    test "[BE_8_2] attempts are append-only", %{event: event} do
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 200, "ok"))
      :ok = deliver(event)

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Repo.update_all(Attempt, set: [status_code: 500])
      end
    end

    # Two overlapping attempts of the event, both started while it was
    # pending, end in either order.
    for {order, label} <- [
          {[:delivered, :failed], "the success first"},
          {[:failed, :delivered], "the failure first"}
        ] do
      test "[BE_8_9] overlapping attempts are both recorded, and the event stays delivered, #{label}",
           %{event: event} do
        for status <- unquote(order) do
          code = if status == :delivered, do: 204, else: 503
          attempt = %Attempt{url: @url, status_code: code, duration_ms: 5}
          :ok = EventStore.record_attempt(event, attempt, status)
        end

        assert Enum.map(attempts(), &{&1.number, &1.status_code}) ==
                 Enum.with_index(unquote(order), 1)
                 |> Enum.map(fn {status, number} ->
                   {number, if(status == :delivered, do: 204, else: 503)}
                 end)

        assert [%Event{status: :delivered}] = events()
      end
    end

    test "[BE_11_16] posts the stored payload to the checked address of its host, signed, and marks it delivered",
         %{event: event, endpoint: endpoint} do
      test = self()

      Req.Test.stub(WebhookClient, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:delivered, conn, body})
        Plug.Conn.send_resp(conn, 204, "")
      end)

      assert deliver(event) == :ok

      assert_received {:delivered, conn, body}
      assert conn.method == "POST"
      # The address that the host resolved to, checked as public.
      assert conn.host == public_address()
      assert conn.request_path == "/webhooks"
      assert body == event.payload
      assert Plug.Conn.get_req_header(conn, "webhook-id") == [event.public_id]
      assert Plug.Conn.get_req_header(conn, "content-type") == ["application/json"]

      [timestamp] = Plug.Conn.get_req_header(conn, "webhook-timestamp")
      assert abs(String.to_integer(timestamp) - System.os_time(:second)) < 5

      assert Plug.Conn.get_req_header(conn, "webhook-signature") ==
               [
                 Signature.sign(
                   endpoint.secret,
                   event.public_id,
                   String.to_integer(timestamp),
                   body
                 )
               ]

      assert [%Attempt{number: 1, status_code: 204, error: nil, url: @url}] = attempts()
      assert Repo.reload!(event).status == :delivered
    end

    test "[BE_11_16] refuses without connecting a host that resolves to a private address",
         %{event: event, endpoint: endpoint} do
      Req.Test.stub(WebhookClient, fn _conn -> flunk("connected") end)

      for {host, error} <- [
            {"private.example", "the host does not resolve to a public address"},
            {"mixed.example", "the host does not resolve to a public address"},
            {"unknown.example", "the host could not be resolved"}
          ] do
        # As if the name resolved elsewhere after the URL was set.
        url = "https://#{host}/webhooks"
        Repo.update_all(from(e in Endpoint, where: e.id == ^endpoint.id), set: [url: url])

        assert {:error, {:no_response, ^error}} = deliver(event)
      end

      assert Enum.map(attempts(), & &1.error) == [
               "the host does not resolve to a public address",
               "the host does not resolve to a public address",
               "the host could not be resolved"
             ]

      assert Repo.reload!(event).status == :pending
    end
  end

  test "[BE_8_2] retries 8 attempts in all, over about 28 hours" do
    assert DeliveryWorker.new(%{event_id: 1}).changes.max_attempts == 8

    waits = Enum.map(1..7, &DeliveryWorker.backoff(%Oban.Job{attempt: &1}))
    assert waits == [5, 300, 1_800, 7_200, 18_000, 36_000, 36_000]
    assert_in_delta Enum.sum(waits) / 3_600, 28, 0.5
  end

  describe "reviewing the events" do
    setup :with_endpoint

    setup ctx do
      {:ok, _transaction} = earn(ctx, "order-1")
      {:ok, _transaction} = earn(ctx, "order-2")
      [first, second] = events()
      %{first: first, second: second}
    end

    test "[BE_8_3] lists the partner's events newest first, a page at a time", ctx do
      assert {:ok, %{entries: [newest], total: 2, page: %{number: 1, size: 1}}} =
               Webhooks.list_events(ctx.partner, %{size: 1})

      assert newest.id == ctx.second.id
      assert {:ok, %{entries: [], total: 0}} = Webhooks.list_events(Ecto.UUID.generate(), %{})
      assert Webhooks.list_events(ctx.partner, %{size: 0}) == {:error, :invalid_page}
    end

    test "[BE_8_3] fetches an event of the partner with its attempts in order", ctx do
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 500, "boom"))
      {:error, _reason} = perform_job(DeliveryWorker, %{event_id: ctx.first.id})
      {:error, _reason} = perform_job(DeliveryWorker, %{event_id: ctx.first.id}, attempt: 2)

      assert {:ok, %Event{attempts: [%Attempt{number: 1}, %Attempt{number: 2}]} = event} =
               Webhooks.fetch_event(ctx.partner, ctx.first.public_id)

      assert event.id == ctx.first.id

      assert Webhooks.fetch_event(Ecto.UUID.generate(), ctx.first.public_id) ==
               {:error, :not_found}

      assert Webhooks.fetch_event(ctx.partner, "evt_unknown") == {:error, :not_found}
    end

    test "[BE_8_3] redelivers only a failed event, with a new job for the same event", ctx do
      assert Webhooks.redeliver_event(ctx.partner, ctx.first.public_id, test_actor()) ==
               {:error, :not_failed}

      Repo.update_all(from(e in Event, where: e.id == ^ctx.first.id), set: [status: :failed])

      assert {:ok, %Event{status: :pending}} =
               Webhooks.redeliver_event(ctx.partner, ctx.first.public_id, test_actor())

      assert Repo.reload!(ctx.first).status == :pending
      assert length(all_enqueued(worker: DeliveryWorker, args: %{event_id: ctx.first.id})) == 2

      assert Webhooks.redeliver_event(Ecto.UUID.generate(), ctx.first.public_id, test_actor()) ==
               {:error, :not_found}
    end
  end

  describe "delivering end to end" do
    setup :with_endpoint

    defp drain, do: Oban.drain_queue(queue: :webhooks, with_scheduled: true, with_recursion: true)

    # Stubs an endpoint that answers 503 the first `failures` times, then 200,
    # and returns its function, for a stub that wraps it.
    defp failing_then_ok(failures) do
      counter = :counters.new(1, [])

      answer = fn conn ->
        :counters.add(counter, 1, 1)

        if :counters.get(counter, 1) <= failures,
          do: Plug.Conn.send_resp(conn, 503, "down"),
          else: Plug.Conn.send_resp(conn, 200, "ok")
      end

      Req.Test.stub(WebhookClient, answer)
      answer
    end

    test "[BE_8_4] a failing endpoint is retried after the backoff of D62, then delivered", ctx do
      failing_then_ok(2)
      {:ok, _transaction} = earn(ctx)

      assert %{failure: 1} = Oban.drain_queue(queue: :webhooks)
      [job] = Repo.all(Oban.Job, prefix: "oban")
      assert job.state == "retryable"
      assert_in_delta DateTime.diff(job.scheduled_at, job.attempted_at), 5, 1

      assert %{failure: 1, success: 1} = drain()

      assert [
               %Attempt{number: 1, status_code: 503},
               %Attempt{number: 2, status_code: 503},
               %Attempt{number: 3, status_code: 200}
             ] = attempts()

      assert [%Event{status: :delivered}] = events()
    end

    test "[BE_8_4] gives up after 8 attempts, marks the event failed, and records each one",
         ctx do
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 500, "boom"))
      {:ok, _transaction} = earn(ctx)

      assert %{failure: 7, discard: 1} = drain()

      assert Enum.map(attempts(), & &1.number) == Enum.to_list(1..8)
      assert Enum.all?(attempts(), &(&1.status_code == 500))
      assert [%Event{status: :failed}] = events()
    end

    test "[BE_8_4] a redelivered failed event keeps its id, continues its attempts, and arrives",
         ctx do
      test = self()
      Req.Test.stub(WebhookClient, &Plug.Conn.send_resp(&1, 500, "boom"))
      {:ok, _transaction} = earn(ctx)
      drain()
      [%Event{status: :failed, public_id: id}] = events()

      Req.Test.stub(WebhookClient, fn conn ->
        send(test, {:delivered, Plug.Conn.get_req_header(conn, "webhook-id")})
        Plug.Conn.send_resp(conn, 204, "")
      end)

      {:ok, _event} = Webhooks.redeliver_event(ctx.partner, id, test_actor())
      assert %{success: 1} = drain()

      assert_received {:delivered, [^id]}
      assert [%Attempt{number: 9, status_code: 204}] = Enum.drop(attempts(), 8)
      assert [%Event{status: :delivered, public_id: ^id}] = events()
    end

    test "[BE_8_4] a retried movement is delivered once, and every attempt carries one id", ctx do
      test = self()
      failing = failing_then_ok(1)

      Req.Test.stub(WebhookClient, fn conn ->
        send(test, {:posted, Plug.Conn.get_req_header(conn, "webhook-id")})
        failing.(conn)
      end)

      {:ok, first} = earn(ctx)
      {:ok, retried} = earn(ctx)
      assert retried.public_id == first.public_id

      assert %{failure: 1, success: 1} = drain()

      assert_received {:posted, [id]}
      assert_received {:posted, [^id]}
      refute_received {:posted, _id}
      assert [%Event{public_id: ^id, status: :delivered}] = events()
    end

    test "[BE_8_4] the partner verifies each delivery with its secret", ctx do
      test = self()

      Req.Test.stub(WebhookClient, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:delivered, conn.req_headers, body})
        Plug.Conn.send_resp(conn, 200, "")
      end)

      {:ok, _transaction} = earn(ctx)
      drain()

      assert_received {:delivered, headers, body}
      now = System.os_time(:second)
      assert Signature.verify(ctx.endpoint.secret, headers, body, now) == :ok

      assert Signature.verify(ctx.endpoint.secret, headers, body <> " ", now) ==
               {:error, :invalid_signature}
    end
  end

  describe "the demo receiver" do
    test "[BE_8_5] switches between the demo receiver and the partner's URL, keeping the secret",
         %{partner: partner} do
      {:ok, own} = Webhooks.put_endpoint(partner, %{url: @url}, test_actor())
      refute Webhooks.demo_receiver?(own)

      {:ok, demo} = Webhooks.put_endpoint(partner, %{demo_receiver: true}, test_actor())
      assert Webhooks.demo_receiver?(demo)
      assert demo.secret == own.secret

      {:ok, back} =
        Webhooks.put_endpoint(partner, %{demo_receiver: false, url: @url}, test_actor())

      assert back.url == @url
    end

    test "[BE_8_5] rotates the secret, of the demo receiver's endpoint too", %{partner: partner} do
      {:ok, first} = Webhooks.rotate_secret(partner, test_actor())
      {:ok, rotated} = Webhooks.rotate_secret(partner, test_actor())

      assert "whsec_" <> _key = rotated.secret
      assert rotated.secret != first.secret
      assert Webhooks.demo_receiver?(rotated)
      assert {:ok, %Endpoint{secret: secret}} = Webhooks.fetch_endpoint(partner)
      assert secret == rotated.secret
    end

    test "[BE_8_5] accepts plain http to the local server where it is allowed", %{
      partner: partner
    } do
      assert {:ok, endpoint} =
               Webhooks.put_endpoint(partner, %{url: "http://localhost:4000/hooks"}, test_actor())

      assert endpoint.url == "http://localhost:4000/hooks"

      assert {:error, {:invalid, %{url: :invalid_format}}} =
               Webhooks.put_endpoint(
                 partner,
                 %{url: "http://localhost.evil.example/x"},
                 test_actor()
               )
    end

    test "[BE_8_7] a registered partner has its endpoint at the demo receiver, which no read creates",
         %{partner: partner} do
      assert {:ok, %Endpoint{enabled: true, secret: "whsec_" <> _key} = endpoint} =
               Webhooks.fetch_endpoint(partner)

      assert endpoint.url == Webhooks.demo_receiver_url(partner)
      assert endpoint.url =~ ~r{^http://localhost:\d+/api/demo/webhook-receiver/#{partner}$}
      assert Webhooks.demo_receiver?(endpoint)

      {:ok, %{public_id: bare}} =
        PartnerStore.register(
          Partner.create_changeset(%{name: "Bare #{System.unique_integer()}"})
        )

      assert Webhooks.fetch_endpoint(bare) == {:error, :partner_not_found}
      assert Webhooks.fetch_endpoint("42") == {:error, :partner_not_found}
      assert Repo.get_by(Endpoint, partner_id: bare) == nil
    end

    test "[BE_8_7] a movement of a partner without its endpoint fails instead of notifying nothing",
         ctx do
      Repo.delete_all(from e in Endpoint, where: e.partner_id == ^ctx.partner)

      assert_raise RuntimeError, ~r/no webhook endpoint/, fn -> earn(ctx) end
    end

    test "[BE_8_7] a partner notifies the demo receiver by default; only a disabled endpoint records nothing",
         ctx do
      {:ok, _transaction} = earn(ctx)
      assert [%Event{}] = events()

      {:ok, _endpoint} =
        Webhooks.put_endpoint(ctx.partner, %{enabled: false, demo_receiver: true}, test_actor())

      {:ok, _transaction} = earn(ctx, "order-2")

      assert length(events()) == 1
    end

    test "[BE_8_7] stores the secret encrypted, and an update keeps it",
         %{partner: partner} do
      {:ok, created} = Webhooks.fetch_endpoint(partner)

      {:ok, updated} =
        Webhooks.put_endpoint(partner, %{url: @url <> "/v2", enabled: false}, test_actor())

      assert "whsec_" <> _key = created.secret
      assert %Endpoint{url: @url <> "/v2", enabled: false} = updated
      assert updated.secret == created.secret
      assert {:ok, %Endpoint{id: id}} = Webhooks.fetch_endpoint(partner)
      assert id == created.id

      %{rows: [[stored]]} =
        Repo.query!("SELECT secret FROM webhooks.endpoints WHERE partner_id = $1", [
          Ecto.UUID.dump!(partner)
        ])

      refute stored =~ created.secret
    end
  end

  describe "managing the endpoint" do
    test "[BE_8_11] accepts only an https URL, for a known partner's endpoint, by field error code",
         %{partner: partner} do
      assert {:error, {:invalid, %{url: :invalid_format}}} =
               Webhooks.put_endpoint(partner, %{url: "http://partner.example.com"}, test_actor())

      assert {:error, {:invalid, %{url: :required}}} =
               Webhooks.put_endpoint(partner, %{url: ""}, test_actor())

      assert {:error, {:invalid, %{url: :too_long}}} =
               Webhooks.put_endpoint(
                 partner,
                 %{url: @url <> String.duplicate("x", 2048)},
                 test_actor()
               )

      assert {:error, {:invalid, %{enabled: :invalid_format}}} =
               Webhooks.put_endpoint(partner, %{url: @url, enabled: "maybe"}, test_actor())

      assert {:error, :partner_not_found} =
               Webhooks.put_endpoint("42", %{url: @url}, test_actor())

      assert {:error, :partner_not_found} =
               Webhooks.put_endpoint(Ecto.UUID.generate(), %{url: @url}, test_actor())

      assert {:ok, %Endpoint{url: @url}} =
               Webhooks.put_endpoint(partner, %{url: @url}, test_actor())
    end

    test "[BE_8_25] sets the share of deliveries the demo receiver fails, from 0 to 100",
         %{partner: partner} do
      demo_url = Webhooks.demo_receiver_url(partner)

      {:ok, failing} =
        Webhooks.put_endpoint(
          partner,
          %{demo_receiver: true, demo_failure_rate: 30},
          test_actor()
        )

      assert failing.url == demo_url <> "?fail=503&rate=30"
      assert Webhooks.demo_receiver?(failing)
      assert Webhooks.demo_failure_rate(failing) == 30

      {:ok, accepting} =
        Webhooks.put_endpoint(partner, %{demo_receiver: true, demo_failure_rate: 0}, test_actor())

      assert accepting.url == demo_url
      assert Webhooks.demo_failure_rate(accepting) == 0

      for rate <- [-1, 101, 2.5, "30"] do
        assert {:error, {:invalid, %{demo_failure_rate: :invalid_format}}} =
                 Webhooks.put_endpoint(
                   partner,
                   %{demo_receiver: true, demo_failure_rate: rate},
                   test_actor()
                 )
      end

      {:ok, own} =
        Webhooks.put_endpoint(partner, %{url: @url, demo_failure_rate: 30}, test_actor())

      assert own.url == @url
      assert Webhooks.demo_failure_rate(own) == 0
    end

    test "[BE_11_16] refuses a URL whose host is or resolves to a private or reserved address",
         %{partner: partner} do
      for url <- [
            "https://127.0.0.1/hooks",
            "https://169.254.169.254/latest",
            "https://10.1.2.3/hooks",
            "https://192.168.1.1/hooks",
            "https://[::1]/hooks",
            "https://[fd00::1]/hooks",
            "https://[::ffff:10.0.0.1]/hooks",
            "https://private.example/hooks",
            "https://api.internal/hooks",
            "https://mixed.example/hooks"
          ] do
        assert {:error, {:invalid, %{url: :invalid_format}}} =
                 Webhooks.put_endpoint(partner, %{url: url}, test_actor()),
               url
      end

      # A name that does not resolve yet, which each delivery checks again.
      for url <- ["https://unknown.example/hooks", "https://93.184.215.14/hooks", @url] do
        assert {:ok, %Endpoint{url: ^url}} =
                 Webhooks.put_endpoint(partner, %{url: url}, test_actor())
      end
    end
  end

  describe "the end of an import" do
    setup :with_endpoint

    defp completed_import(partner) do
      user =
        SqlConstraints.insert_user!("importer#{System.unique_integer([:positive])}@x.example")

      row = %{line: 1, record: :customer, customer_reference: "C-1", data: %{}}

      {:ok, import} =
        ImportStore.insert_import(Import.new(partner, {:user, user, "ada@example.com"}, 1), [row])

      %{import | status: :completed, applied_rows: 1}
    end

    test "[BE_10_6] records one event with its totals and enqueues its delivery", ctx do
      import = completed_import(ctx.partner)
      assert :ok = Webhooks.record_import(import)
      assert :ok = Webhooks.record_import(import)

      assert [%Event{type: :"import.completed", status: :pending} = event] = events()
      assert event.import_id == import.public_id
      assert event.transaction_id == nil
      assert_enqueued(worker: DeliveryWorker, args: %{event_id: event.id})
      assert [_job] = all_enqueued(worker: DeliveryWorker)

      assert Jason.decode!(event.payload) == %{
               "id" => event.public_id,
               "type" => "import.completed",
               "timestamp" => DateTime.to_iso8601(import.updated_at),
               "data" => %{
                 "id" => import.public_id,
                 "totalRows" => 1,
                 "appliedRows" => 1,
                 "failedRows" => 0,
                 "insertedAt" => DateTime.to_iso8601(import.inserted_at)
               }
             }
    end

    test "[BE_10_6] records nothing for a disabled endpoint", %{partner: partner} do
      {:ok, _endpoint} =
        Webhooks.put_endpoint(partner, %{url: @url, enabled: false}, test_actor())

      assert :ok = Webhooks.record_import(completed_import(partner))
      assert events() == []
    end

    test "[BE_10_6] the database rejects an event of the wrong kind", ctx do
      :ok = Webhooks.record_import(completed_import(ctx.partner))

      for change <- ["type = 'transaction.earned'", "import_id = NULL"] do
        assert SqlConstraints.error_code("UPDATE webhooks.events SET #{change}", []) ==
                 :check_violation
      end
    end
  end

  describe "the audit log" do
    setup :with_endpoint

    # The webhook entries of the partner, oldest first, without their ids.
    defp webhook_entries(partner) do
      from(e in Entry,
        where: e.partner_id == ^partner and like(type(e.action, :string), "webhook_%"),
        order_by: e.id,
        select: {e.action, e.actor_label, e.subject_type, e.details}
      )
      |> Repo.all()
    end

    test "[BE_11_30] records setting the endpoint and rotating its secret as the actor, each time",
         %{partner: partner} do
      {:ok, _endpoint} =
        Webhooks.put_endpoint(partner, %{url: @url, enabled: false}, test_actor())

      {:ok, _endpoint} = Webhooks.rotate_secret(partner, test_actor())
      {:ok, _endpoint} = Webhooks.rotate_secret(partner, test_actor())
      {_type, _id, label} = test_actor()

      assert webhook_entries(partner) == [
               {:webhook_endpoint_set, label, :webhook_endpoint,
                %{"url" => @url, "enabled" => true}},
               {:webhook_endpoint_set, label, :webhook_endpoint,
                %{"url" => @url, "enabled" => false}},
               {:webhook_secret_rotated, label, :webhook_endpoint, %{"url" => @url}},
               {:webhook_secret_rotated, label, :webhook_endpoint, %{"url" => @url}}
             ]
    end

    test "[BE_11_30] records each redelivery of a failed event, with its id", ctx do
      {:ok, _transaction} = earn(ctx)
      [event] = events()
      Repo.update_all(from(e in Event, where: e.id == ^event.id), set: [status: :failed])
      {:ok, _event} = Webhooks.redeliver_event(ctx.partner, event.public_id, test_actor())
      Repo.update_all(from(e in Event, where: e.id == ^event.id), set: [status: :failed])
      {:ok, _event} = Webhooks.redeliver_event(ctx.partner, event.public_id, test_actor())
      {_type, _id, label} = test_actor()

      redelivered =
        {:webhook_event_redelivered, label, :webhook_event, %{"event_id" => event.public_id}}

      assert Enum.drop(webhook_entries(ctx.partner), 1) == [redelivered, redelivered]
    end

    test "[BE_11_30] a rejected change records nothing", ctx do
      {:ok, _transaction} = earn(ctx)
      [event] = events()
      before = webhook_entries(ctx.partner)

      assert {:error, {:invalid, _errors}} =
               Webhooks.put_endpoint(
                 ctx.partner,
                 %{url: "http://partner.example.com"},
                 test_actor()
               )

      assert {:error, :partner_not_found} = Webhooks.rotate_secret("42", test_actor())

      assert Webhooks.redeliver_event(ctx.partner, event.public_id, test_actor()) ==
               {:error, :not_failed}

      assert webhook_entries(ctx.partner) == before
    end
  end
end
