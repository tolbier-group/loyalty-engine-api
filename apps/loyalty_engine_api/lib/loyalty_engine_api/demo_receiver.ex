defmodule LoyaltyEngineApi.DemoReceiver do
  @moduledoc """
  The demo receiver (step 8.5), standing in for a partner's server, so the
  demo shows the webhooks arriving without one. Every partner's endpoint
  points here until it sets its own (D62).

  `POST /api/demo/webhook-receiver/:partner_id` takes a delivery: it checks
  its signature with the partner's secret, as a partner does, and answers
  `204`, or `401` when it does not verify, without keeping it (step 11.17):
  the route is public, so anyone who knows a partner's id could otherwise
  fill its inbox with forged deliveries. `?fail=503` answers that status
  instead, `&times=2` only for the first 2 arrivals of each event, and
  `&rate=30` for 30% of the arrivals at random (step 8.25), so the demo shows
  retries and failed events. A body over 1 MB answers `413`, and one that
  cannot be read `400`, without entering the inbox. It keeps what it received in
  `DemoReceiver.Inbox`, which only the partner reads, through
  `GET /api/v1/demo-receiver/deliveries` (step 8.8).

  It is a plug of the endpoint, before the JSON:API content type check and
  the body parser, since it takes plain JSON and needs the body's exact bytes
  to check the signature. It is not part of the API and its description.
  """

  @behaviour Plug

  import Plug.Conn

  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngineApi.DemoReceiver.Inbox
  alias LoyaltyEngineApi.JsonApi.ResourceId

  @max_body 1_000_000

  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(%Plug.Conn{path_info: ["api", "demo", "webhook-receiver", partner_id]} = conn, _opts) do
    conn |> handle(partner_id) |> halt()
  end

  def call(conn, _opts), do: conn

  defp handle(%Plug.Conn{method: "POST"} = conn, partner_id) do
    case Webhooks.fetch_endpoint(partner_id) do
      {:ok, endpoint} -> read_delivery(conn, endpoint)
      {:error, :partner_not_found} -> send_json(conn, 404, %{error: "unknown partner"})
    end
  end

  defp handle(conn, _partner_id),
    do: conn |> put_resp_header("allow", "POST") |> send_resp(405, "")

  # A body over the limit, or one that cannot be read, is answered without
  # entering the inbox (step 8.10).
  defp read_delivery(conn, endpoint) do
    case read_body(conn, length: @max_body) do
      {:ok, body, conn} -> receive_delivery(conn, endpoint, body)
      {:more, _partial, conn} -> send_json(conn, 413, %{error: "body over #{@max_body} bytes"})
      {:error, reason} -> send_json(conn, 400, %{error: "unreadable body: #{inspect(reason)}"})
    end
  end

  defp receive_delivery(conn, endpoint, body) do
    case Webhooks.verify_delivery(
           endpoint.secret,
           conn.req_headers,
           body,
           System.os_time(:second)
         ) do
      :ok -> keep_delivery(conn, endpoint, body)
      {:error, _reason} -> send_json(conn, 401, %{error: "the signature does not verify"})
    end
  end

  defp keep_delivery(conn, endpoint, body) do
    webhook_id = conn |> get_req_header("webhook-id") |> List.first()
    status = status(conn, endpoint.partner_id, webhook_id)
    payload = decode(body)

    :ok =
      Inbox.record(endpoint.partner_id, %{
        id: ResourceId.generate(),
        webhook_id: webhook_id,
        event_type: (is_map(payload) && payload["type"]) || nil,
        verified: true,
        answered_with: status,
        received_at: DateTime.utc_now(),
        payload: payload
      })

    send_resp(conn, status, "")
  end

  # A verified delivery answers 204, unless the query chose a failure, for
  # its first `times` arrivals or for every one, and, with `rate`, only for
  # that percentage of them, drawn at random. Only a failure with `times`
  # counts the event's arrivals, so ordinary deliveries keep no counter.
  defp status(conn, partner_id, webhook_id) do
    query = fetch_query_params(conn).query_params

    with {fail, ""} when fail in 400..599 <- Integer.parse(Map.get(query, "fail", "")),
         true <- drawn?(Map.get(query, "rate")),
         true <- failing?(Map.get(query, "times"), partner_id, webhook_id) do
      fail
    else
      _accepted -> 204
    end
  end

  defp drawn?(nil), do: true

  defp drawn?(rate) do
    case Integer.parse(rate) do
      {rate, ""} when rate in 0..100 -> :rand.uniform(100) <= rate
      _invalid -> true
    end
  end

  defp failing?(nil, _partner_id, _webhook_id), do: true

  defp failing?(times, partner_id, webhook_id) do
    case Integer.parse(times) do
      {times, ""} -> Inbox.arrive(partner_id, webhook_id) <= times
      _invalid -> true
    end
  end

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, payload} -> payload
      {:error, _reason} -> body
    end
  end

  defp send_json(conn, status, document) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(document))
  end
end
