defmodule LoyaltyEngine.Webhooks.UseCases.DeliverEvent do
  @moduledoc """
  Use case that makes one delivery attempt of an event (D62): it signs the
  stored payload with the endpoint's secret and a fresh timestamp, posts it to
  the address that `Destination` checked, and records the attempt. A host
  that resolves to no public address fails the attempt without connecting
  (step 11.16). Only a `2xx` answer delivers it. A failed attempt
  returns an error, so the job mechanism retries it, and the last one marks
  the event `failed`.
  """

  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Webhooks.Attempt
  alias LoyaltyEngine.Webhooks.Destination
  alias LoyaltyEngine.Webhooks.Ports.DeliveryLog
  alias LoyaltyEngine.Webhooks.Ports.WebhookSender
  alias LoyaltyEngine.Webhooks.Signature

  @typedoc "Why an attempt did not deliver the event."
  @type error :: :not_found | {:status, pos_integer()} | {:no_response, String.t()}

  @doc "Attempts to deliver the event of the id; `last?` tells whether no retry follows."
  @spec call(pos_integer(), boolean()) :: :ok | {:error, error()}
  def call(event_id, last?) do
    with {:ok, event, endpoint} <- delivery_log().fetch_delivery(event_id) do
      if event.status == :delivered, do: :ok, else: attempt(event, endpoint, last?)
    end
  end

  defp attempt(event, endpoint, last?) do
    headers =
      [{"content-type", "application/json"}] ++
        Signature.headers(
          endpoint.secret,
          event.public_id,
          System.os_time(:second),
          event.payload
        )

    started = System.monotonic_time(:millisecond)
    result = post(endpoint.url, headers, event.payload)
    duration_ms = System.monotonic_time(:millisecond) - started

    attempt = attempt_of(result, endpoint.url, duration_ms)
    delivered? = Attempt.delivered?(attempt)
    :ok = delivery_log().record_attempt(event, attempt, status(delivered?, last?))

    if delivered?, do: :ok, else: {:error, error_of(result)}
  end

  defp post(url, headers, body) do
    case Destination.resolve(url) do
      {:ok, destination} -> webhook_sender().post(url, destination, headers, body)
      {:error, reason} -> {:error, refusal(reason)}
    end
  end

  # As neutral as possible: a partner learns no more than its URL's host
  # already tells.
  defp refusal(:not_public), do: "the host does not resolve to a public address"
  defp refusal(:unresolved), do: "the host could not be resolved"

  defp attempt_of({:ok, status}, url, duration_ms),
    do: %Attempt{url: url, status_code: status, duration_ms: duration_ms}

  defp attempt_of({:error, error}, url, duration_ms),
    do: %Attempt{url: url, error: error, duration_ms: duration_ms}

  defp status(true, _last?), do: :delivered
  defp status(false, true), do: :failed
  defp status(false, false), do: :pending

  defp error_of({:ok, status}), do: {:status, status}
  defp error_of({:error, error}), do: {:no_response, error}

  @spec delivery_log() :: DeliveryLog.t()
  defp delivery_log, do: Config.fetch!(LoyaltyEngine.Webhooks, :delivery_log)

  @spec webhook_sender() :: WebhookSender.t()
  defp webhook_sender, do: Config.fetch!(LoyaltyEngine.Webhooks, :webhook_sender)
end
