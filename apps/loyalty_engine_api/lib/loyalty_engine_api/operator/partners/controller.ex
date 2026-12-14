defmodule LoyaltyEngineApi.Operator.Partners.Controller do
  @moduledoc """
  The operator's view of every partner (D49): each with its programs and the
  number of members it enrolled. An operator also onboards a partner with its
  first program and partner user, who is invited by email (D51).
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Members
  alias LoyaltyEngine.Partners
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Operator.OpenApi
  alias LoyaltyEngineApi.Operator.Partners.JSON
  alias LoyaltyEngineApi.Operator.Partners.Params

  tags(["Operator"])

  operation(:create,
    operation_id: "onboardPartner",
    summary: "Onboard a partner",
    description:
      "Creates a partner, its first program, named after the partner unless `programName` " <>
        "is given, and, with `userEmail`, its first partner user, all or none. The user " <>
        "gets an invitation email with a sign-in link valid for a configured time, 7 days " <>
        "by default. `Location` has the " <>
        "partner's path. Operators only.",
    parameters: [OpenApiSchema.csrf_token_parameter()],
    request_body:
      {"A partners document", OpenApiSchema.media_type(), OpenApi.Onboarding, required: true},
    security: OpenApiSchema.security(),
    responses:
      [{201, OpenApiSchema.response("The partner and its program", OpenApi.PartnerDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 406, 409, 415, 422])
  )

  operation(:index,
    operation_id: "listAllPartners",
    summary: "List every partner",
    description: "Every partner, with its programs and number of members. Operators only.",
    parameters: OpenApiSchema.page_parameters(),
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response(
           "A page of partners and their programs",
           OpenApi.PartnerCollection
         )}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 406])
  )

  operation(:show,
    operation_id: "getAnyPartner",
    summary: "Get any partner",
    description: "A partner, with its programs and number of members. Operators only.",
    parameters: [OpenApiSchema.id_parameter(:id, "The partner's public id")],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The partner and its programs", OpenApi.PartnerDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attrs} <- Params.onboarding(params),
         {:ok, %{partner: partner}} <- Partners.onboard(attrs, conn.assigns.actor) do
      conn
      |> put_resp_header("location", ~p"/api/v1/operator/partners/#{partner.public_id}")
      |> Response.send_document(201, JSON.show(partner, details([partner])))
    else
      {:error, reason} -> send_error(conn, reason)
    end
  end

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Partners.list_partners(page) do
      Response.send_document(conn, 200, JSON.index(listing, details(listing.entries)))
    else
      {:error, reason} -> Response.send_common_error(conn, reason)
    end
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, partner} <- Partners.fetch_partner(id) do
      Response.send_document(conn, 200, JSON.show(partner, details([partner])))
    else
      {:error, reason} -> Response.send_common_error(conn, reason)
    end
  end

  defp send_error(conn, {:invalid, errors}) do
    errors =
      for {field, code} <- errors,
          do: Error.invalid_attribute(attribute(field), code, invalid_detail(field, code))

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, taken) when taken in [:name_taken, :currency_taken, :email_taken] do
    field = taken_field(taken)

    error =
      Error.invalid_attribute(attribute(field), "taken", "#{attribute(field)} is already used")

    Response.send_errors(conn, 422, [error])
  end

  defp send_error(conn, :client_generated_id) do
    error =
      Error.new(403, code: "client_generated_id", detail: "the server generates partner ids")

    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, reason), do: Response.send_common_error(conn, reason)

  defp taken_field(:name_taken), do: :name
  defp taken_field(:currency_taken), do: :currency
  defp taken_field(:email_taken), do: :user_email

  defp attribute(:program_name), do: "programName"
  defp attribute(:user_email), do: "userEmail"
  defp attribute(field), do: to_string(field)

  defp invalid_detail(field, :required), do: "#{attribute(field)} is required"
  defp invalid_detail(field, :too_long), do: "#{attribute(field)} is longer than 100 characters"
  defp invalid_detail(field, _code), do: "#{attribute(field)} has an invalid format"

  defp details(partners) do
    ids = Enum.map(partners, & &1.public_id)

    %{
      programs: Ledger.list_programs_by_partners(ids),
      member_counts: Members.count_enrolments_by_partners(ids)
    }
  end
end
