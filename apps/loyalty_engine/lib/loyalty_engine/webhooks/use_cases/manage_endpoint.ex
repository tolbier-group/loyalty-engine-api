defmodule LoyaltyEngine.Webhooks.UseCases.ManageEndpoint do
  @moduledoc """
  Use case that reads, sets, and rotates the secret of a partner's webhook
  endpoint (D62). Every partner gets one at the demo receiver, enabled, when
  it is registered (step 8.7), so the demo notifies with no setup and no read
  writes. A new endpoint and a rotation generate a secret, which the endpoint
  returned by a rotation carries, to show once; an update keeps it. The demo
  receiver's URL can ask it to fail a share of the deliveries at random, so
  the retries can be tried by hand (step 8.25). A partner's own URL must
  reach a public address (step 11.16): one whose host is, or resolves to, a
  private or reserved address is invalid.

  Setting the endpoint and rotating its secret record the actor's
  `webhook_endpoint_set`, with the URL and whether it is enabled, or
  `webhook_secret_rotated`, with the URL, in the audit log in the same
  transaction, each time (D58, D74); each whole use case runs as the audited
  change. Creating the endpoint of a new partner is part of its onboarding.
  """

  alias LoyaltyEngine.Audit
  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Infrastructure.Config
  alias LoyaltyEngine.Infrastructure.PublicId
  alias LoyaltyEngine.Webhooks.Destination
  alias LoyaltyEngine.Webhooks.Endpoint
  alias LoyaltyEngine.Webhooks.Ports.EndpointRegistrar

  @typedoc """
  The attributes a partner sets, or `demo_receiver: true` for the demo
  receiver's URL, with the percentage of deliveries it fails in
  `demo_failure_rate`.
  """
  @type attrs :: %{
          optional(:url) => term(),
          optional(:enabled) => term(),
          optional(:demo_receiver) => term(),
          optional(:demo_failure_rate) => term()
        }

  @typedoc "The percentage of deliveries the demo receiver fails, from 0 to 100."
  @type failure_rate :: 0..100

  # The status the demo receiver answers to the deliveries it fails.
  @failure_status 503

  @doc """
  Creates the partner's endpoint at the demo receiver, enabled, with a new
  secret, when the partner is registered (step 8.7).
  """
  @spec create(Ecto.UUID.t()) :: :ok
  def create(partner_id) do
    {:ok, _endpoint} =
      endpoint_registrar().create_endpoint(
        partner_id,
        %{url: demo_receiver_url(partner_id)},
        Endpoint.generate_secret()
      )

    :ok
  end

  @doc "The partner's endpoint, which every partner has from its registration."
  @spec fetch(term()) :: {:ok, Endpoint.t()} | {:error, :partner_not_found}
  def fetch(partner_id) do
    with {:ok, partner_uuid} <- partner(partner_id) do
      case endpoint_registrar().fetch_endpoint(partner_uuid) do
        {:ok, endpoint} -> {:ok, endpoint}
        {:error, :not_found} -> {:error, :partner_not_found}
      end
    end
  end

  @doc "Updates the partner's endpoint, keeping its secret."
  @spec put(term(), attrs(), Actor.t()) ::
          {:ok, Endpoint.t()} | {:error, :partner_not_found | {:invalid, Endpoint.errors()}}
  def put(partner_id, attrs, actor) do
    Audit.record_with(
      :webhook_endpoint_set,
      actor,
      fn -> update(partner_id, attrs) end,
      &entry(&1, %{url: &1.url, enabled: &1.enabled})
    )
  end

  defp update(partner_id, attrs) do
    with {:ok, partner_uuid} <- partner(partner_id),
         {:ok, attrs} <- with_demo_receiver(partner_uuid, attrs),
         :ok <- reaches_public_address(partner_uuid, attrs) do
      case endpoint_registrar().update_endpoint(partner_uuid, attrs) do
        {:ok, endpoint} -> {:ok, endpoint}
        {:error, :not_found} -> {:error, :partner_not_found}
        {:error, changeset} -> {:error, {:invalid, Endpoint.error_codes(changeset)}}
      end
    end
  end

  @doc "Replaces the secret of the partner's endpoint."
  @spec rotate_secret(term(), Actor.t()) :: {:ok, Endpoint.t()} | {:error, :partner_not_found}
  def rotate_secret(partner_id, actor) do
    Audit.record_with(
      :webhook_secret_rotated,
      actor,
      fn -> rotate(partner_id) end,
      &entry(&1, %{url: &1.url})
    )
  end

  defp rotate(partner_id) do
    with {:ok, _endpoint} <- fetch(partner_id) do
      {:ok, _endpoint} =
        endpoint_registrar().rotate_secret(partner_id, Endpoint.generate_secret())
    end
  end

  @doc "The demo receiver's URL for the partner."
  @spec demo_receiver_url(Ecto.UUID.t()) :: String.t()
  def demo_receiver_url(partner_id) do
    LoyaltyEngine.Webhooks
    |> Config.fetch!(:demo_receiver_url)
    |> String.replace("{partner_id}", partner_id)
  end

  @doc "Whether the endpoint is the demo receiver, whatever share it fails."
  @spec demo_receiver?(Endpoint.t()) :: boolean()
  def demo_receiver?(endpoint) do
    [address | _query] = String.split(endpoint.url, "?", parts: 2)
    address == demo_receiver_url(endpoint.partner_id)
  end

  @doc """
  The percentage of deliveries the endpoint's demo receiver fails, kept in
  its URL's `rate`; 0 for a partner's own URL.
  """
  @spec demo_failure_rate(Endpoint.t()) :: failure_rate()
  def demo_failure_rate(endpoint) do
    with true <- demo_receiver?(endpoint),
         %URI{query: query} when is_binary(query) <- URI.parse(endpoint.url),
         {rate, ""} when rate in 0..100 <- Integer.parse(URI.decode_query(query)["rate"] || "") do
      rate
    else
      _none -> 0
    end
  end

  # `demo_receiver: true` stands for the demo receiver's URL, failing the
  # share of `demo_failure_rate`; any other value leaves the URL to the
  # attributes, and the rate is ignored.
  defp with_demo_receiver(partner_id, attrs) do
    {rate, attrs} = Map.pop(attrs, :demo_failure_rate, 0)

    case Map.pop(attrs, :demo_receiver) do
      {true, attrs} ->
        with {:ok, rate} <- failure_rate(rate),
             do: {:ok, Map.put(attrs, :url, demo_url(partner_id, rate))}

      {_other, attrs} ->
        {:ok, attrs}
    end
  end

  # A host that does not resolve yet is accepted: each delivery checks the
  # address again before it connects. The demo receiver is the API itself.
  defp reaches_public_address(partner_id, %{url: url}) when is_binary(url) do
    with false <- demo_receiver?(%Endpoint{partner_id: partner_id, url: url}),
         {:error, :not_public} <- Destination.resolve(url) do
      {:error, {:invalid, %{url: :invalid_format}}}
    else
      _reachable -> :ok
    end
  end

  defp reaches_public_address(_partner_id, _attrs), do: :ok

  defp failure_rate(rate) when is_integer(rate) and rate in 0..100, do: {:ok, rate}
  defp failure_rate(_rate), do: {:error, {:invalid, %{demo_failure_rate: :invalid_format}}}

  defp demo_url(partner_id, 0), do: demo_receiver_url(partner_id)

  defp demo_url(partner_id, rate),
    do: demo_receiver_url(partner_id) <> "?fail=#{@failure_status}&rate=#{rate}"

  # The audit entry: the endpoint's partner, a new id each time, as a partner
  # sets its endpoint again and again, and the details (D58).
  defp entry(endpoint, details),
    do: {endpoint.partner_id, {:webhook_endpoint, :each_time}, details}

  defp partner(partner_id) do
    case PublicId.cast(partner_id) do
      {:ok, uuid} -> {:ok, uuid}
      {:error, :not_found} -> {:error, :partner_not_found}
    end
  end

  @spec endpoint_registrar() :: EndpointRegistrar.t()
  defp endpoint_registrar, do: Config.fetch!(LoyaltyEngine.Webhooks, :endpoint_registrar)
end
