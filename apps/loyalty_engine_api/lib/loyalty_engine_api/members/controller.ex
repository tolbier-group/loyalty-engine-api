defmodule LoyaltyEngineApi.Members.Controller do
  @moduledoc """
  Members endpoints. They parse the request with `Members.Params`, call the
  `LoyaltyEngine.Members` facade for the caller's partner, and render the
  result as a JSON:API document or error (D17, D18). A partner reaches only
  the members it enrolled, with what it gave (D46). The documents include the
  members' wallets, which come from
  `LoyaltyEngine.Ledger.list_wallets_by_members/2` with one lookup per
  request.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Members
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Members.JSON
  alias LoyaltyEngineApi.Members.OpenApi
  alias LoyaltyEngineApi.Members.Params

  tags(["Members"])

  operation(:create,
    operation_id: "enrolMember",
    summary: "Enrol a member",
    description:
      "Enrols the partner's customer, linked to the member with the same email, who is " <>
        "created with a wallet when there is none, and emails them a notice. " <>
        "`Location` has the member's path.",
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    request_body:
      {"A members document", OpenApiSchema.media_type(), OpenApi.Enrolment, required: true},
    security: OpenApiSchema.security(),
    responses:
      [{201, OpenApiSchema.response("The member and their wallets", OpenApi.MemberDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 409, 415, 422, 500])
  )

  operation(:index,
    operation_id: "listMembers",
    summary: "List the partner's members",
    parameters: [OpenApiSchema.partner_parameter() | OpenApiSchema.page_parameters()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("A page of members", OpenApi.MemberCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:show,
    operation_id: "fetchMember",
    summary: "Fetch a member the partner enrolled",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the member")
    ],
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response("The member, their wallets, and accounts", OpenApi.MemberDocument)}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attrs} <- Params.enrolment(params),
         {:ok, enrolment} <- enrol(conn, attrs) do
      conn
      |> put_resp_header("location", JSON.path(enrolment.member.public_id))
      |> Response.send_document(201, JSON.show(enrolment, wallets_of(conn, enrolment)))
    else
      error -> send_error(conn, error)
    end
  end

  defp enrol(conn, attrs), do: Members.enrol(conn.assigns.partner_id, attrs, conn.assigns.actor)

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Members.list_members(conn.assigns.partner_id, page) do
      member_ids = Enum.map(listing.entries, & &1.member.public_id)
      wallets = Ledger.list_wallets_by_members(conn.assigns.partner_id, member_ids)
      Response.send_document(conn, 200, JSON.index(listing, wallets))
    else
      error -> send_error(conn, error)
    end
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, enrolment} <- Members.fetch_member(conn.assigns.partner_id, id) do
      Response.send_document(conn, 200, JSON.show(enrolment, wallets_of(conn, enrolment)))
    else
      error -> send_error(conn, error)
    end
  end

  defp wallets_of(conn, enrolment) do
    member_id = enrolment.member.public_id

    %{^member_id => wallets} =
      Ledger.list_wallets_by_members(conn.assigns.partner_id, [member_id])

    wallets
  end

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors,
          do: Error.invalid_attribute(attribute(field), code, invalid_detail(field, code))

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, :customer_reference_taken}) do
    error =
      Error.invalid_attribute(
        "customerReference",
        "taken",
        "customerReference is already used by another member of the partner"
      )

    Response.send_errors(conn, 422, [error])
  end

  defp send_error(conn, {:error, :already_enrolled}) do
    error =
      Error.invalid_attribute(
        "email",
        "taken",
        "the partner already enrolled a member with email"
      )

    Response.send_errors(conn, 422, [error])
  end

  defp send_error(conn, {:error, :client_generated_id}) do
    error =
      Error.new(403,
        code: "client_generated_id",
        detail: "the server generates member ids"
      )

    Response.send_errors(conn, 403, [error])
  end

  # A new member cannot already have a wallet, and the scope always names an
  # existing partner, so these are internal errors.
  defp send_error(conn, {:error, reason}) when reason in [:wallet_exists, :partner_not_found],
    do: Response.send_errors(conn, 500, [Error.new(500)])

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp attribute(:customer_reference), do: "customerReference"
  defp attribute(field), do: to_string(field)

  defp invalid_detail(field, :required), do: "#{attribute(field)} is required"
  defp invalid_detail(field, :too_long), do: "#{attribute(field)} is longer than 100 characters"
  defp invalid_detail(field, :invalid_format), do: "#{attribute(field)} has an invalid format"
end
