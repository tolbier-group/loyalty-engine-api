defmodule LoyaltyEngine.Webhooks.Adapters.Req.WebhookClient do
  @moduledoc """
  Req adapter that posts a webhook delivery (D62): it waits for an answer as
  long as `DeliveryPolicy` says, 10 seconds, follows no redirect, and leaves
  the retries to the job mechanism. It connects to the address that
  `Destination` checked, and gives Mint the URL's host for the `Host`
  header, TLS's server name, and the certificate's check, so no second
  lookup of the name happens (step 11.16). It keeps only the answer's
  status: it stops reading at the body's first chunk, so an endpoint that
  answers an endless body cannot fill the memory (step 11.19).
  The configured `req_options` route the tests' requests to a stub.
  """

  @behaviour LoyaltyEngine.Webhooks.Ports.WebhookSender

  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Webhooks.DeliveryPolicy
  alias LoyaltyEngine.Webhooks.Destination

  @impl true
  @spec post(String.t(), Destination.t(), [{String.t(), String.t()}], binary()) ::
          {:ok, pos_integer()} | {:error, String.t()}
  def post(url, destination, headers, body) do
    timeout_ms = DeliveryPolicy.response_timeout_ms()
    {url, connect_options} = connection(URI.parse(url), destination)

    options =
      Keyword.merge(
        [
          url: url,
          headers: headers,
          body: body,
          receive_timeout: timeout_ms,
          connect_options: [timeout: timeout_ms] ++ connect_options,
          redirect: false,
          retry: false,
          decode_body: false,
          into: &skip_body/2
        ],
        Config.fetch!(LoyaltyEngine.Webhooks, :req_options)
      )

    case Req.post(options) do
      {:ok, %Req.Response{status: status}} -> {:ok, status}
      {:error, exception} -> {:error, Exception.message(exception)}
    end
  end

  defp skip_body({:data, _chunk}, request_and_response), do: {:halt, request_and_response}

  defp connection(uri, :local), do: {uri, []}

  defp connection(%URI{} = uri, address),
    do: {%URI{uri | host: to_string(:inet.ntoa(address))}, [hostname: uri.host]}
end
