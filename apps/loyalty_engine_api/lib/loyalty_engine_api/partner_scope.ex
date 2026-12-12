defmodule LoyaltyEngineApi.PartnerScope do
  @moduledoc """
  Assigns `:partner_id`, the partner whose programs a request reaches (D45),
  and `:actor`, who acts, which the ledger records (D52). It runs after
  `LoyaltyEngineApi.Auth`, which requires credentials since step 7.9 (D48).

  An API key (D47) and a partner user act for their partner. An operator acts
  for the partner named by the `X-Partner-Id` header, and without it gets
  `400` `partner_required` (D52); anyone else who sends the header gets `403`
  `partner_choice_not_allowed`, and a partner that does not exist `404`
  `partner_not_found`. Any other user, such as a member, acts for no partner
  and gets `403` `partner_user_required` (D72).
  """

  @behaviour Plug

  import Plug.Conn

  alias LoyaltyEngine.Identity
  alias LoyaltyEngine.Partners
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.Response

  @header "x-partner-id"

  @doc "The request header by which an operator chooses the partner they act for."
  @spec header() :: String.t()
  def header, do: @header

  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(conn, _opts) do
    {actor, acting} = acting(conn.assigns)

    case partner_id(actor, acting, get_req_header(conn, @header)) do
      {:ok, partner_id} ->
        conn |> assign(:partner_id, partner_id) |> assign(:actor, {actor, acting.public_id})

      {:error, status, code, detail} ->
        conn
        |> Response.send_errors(status, [Error.new(status, code: code, detail: detail)])
        |> halt()
    end
  end

  defp acting(%{current_api_key: api_key}) when api_key != nil, do: {:api_key, api_key}
  defp acting(%{current_user: user}), do: {:user, user}

  defp partner_id(:user, user, []) do
    cond do
      :operator in Identity.roles(user) -> partner_required()
      user.partner_id -> {:ok, user.partner_id}
      true -> partner_user_required()
    end
  end

  defp partner_id(:api_key, api_key, []), do: {:ok, api_key.partner_id}

  defp partner_id(:user, user, [chosen]) do
    if :operator in Identity.roles(user), do: chosen_partner(chosen), else: not_allowed()
  end

  defp partner_id(:api_key, _api_key, _chosen), do: not_allowed()

  defp chosen_partner(chosen) do
    case Partners.fetch_partner(chosen) do
      {:ok, partner} ->
        {:ok, partner.public_id}

      {:error, :not_found} ->
        {:error, 404, "partner_not_found", "the chosen partner does not exist"}
    end
  end

  defp partner_required,
    do:
      {:error, 400, "partner_required",
       "an operator names the partner they act for with #{@header}"}

  defp not_allowed,
    do:
      {:error, 403, "partner_choice_not_allowed",
       "only an operator chooses the partner with #{@header}"}

  defp partner_user_required,
    do:
      {:error, 403, "partner_user_required",
       "only a partner's users, its API keys, and operators act for a partner"}
end
