defmodule LoyaltyEngineApi.Transactions.Controller do
  @moduledoc """
  Ledger endpoints: the actions earn, redeem, and reversal, the transaction
  they create, and the paginated transaction history of a wallet and of the
  whole partner (D18). Each action requires the `Idempotency-Key` header
  and answers `201` with the transaction and its `Location`, also for a retry
  with the same key and request (D28).
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Ledger
  alias LoyaltyEngine.Members
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response
  alias LoyaltyEngineApi.Members.JSON, as: MemberJSON
  alias LoyaltyEngineApi.Transactions.JSON
  alias LoyaltyEngineApi.Transactions.OpenApi
  alias LoyaltyEngineApi.Transactions.Params

  tags(["Ledger"])

  @movement_errors [400, 401, 403, 404, 406, 409, 415, 422]

  operation(:earn,
    operation_id: "earnPoints",
    summary: "Earn points",
    description: "Credits points of a program's currency to a wallet.",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:wallet_id, "Public id of the wallet"),
      OpenApiSchema.idempotency_key_parameter(),
      OpenApiSchema.csrf_token_parameter()
    ],
    request_body:
      {"A transactions document", OpenApiSchema.media_type(), OpenApi.Movement, required: true},
    security: OpenApiSchema.security(),
    responses:
      [{201, OpenApiSchema.response("The earn transaction", OpenApi.TransactionDocument)}] ++
        OpenApiSchema.errors(@movement_errors)
  )

  operation(:redeem,
    operation_id: "redeemPoints",
    summary: "Redeem points",
    description: "Debits points of a program's currency from a wallet that holds enough.",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:wallet_id, "Public id of the wallet"),
      OpenApiSchema.idempotency_key_parameter(),
      OpenApiSchema.csrf_token_parameter()
    ],
    request_body:
      {"A transactions document", OpenApiSchema.media_type(), OpenApi.Movement, required: true},
    security: OpenApiSchema.security(),
    responses:
      [{201, OpenApiSchema.response("The redemption transaction", OpenApi.TransactionDocument)}] ++
        OpenApiSchema.errors(@movement_errors)
  )

  operation(:reverse,
    operation_id: "reverseTransaction",
    summary: "Reverse a transaction",
    description: "Posts the opposite entries of an earn or a redemption, once.",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:transaction_id, "Public id of the transaction to reverse"),
      OpenApiSchema.idempotency_key_parameter(),
      OpenApiSchema.csrf_token_parameter()
    ],
    request_body:
      {"A transactions document", OpenApiSchema.media_type(), OpenApi.Reversal, required: true},
    security: OpenApiSchema.security(),
    responses:
      [{201, OpenApiSchema.response("The reversal transaction", OpenApi.TransactionDocument)}] ++
        OpenApiSchema.errors(@movement_errors)
  )

  operation(:index,
    operation_id: "listTransactions",
    summary: "List a wallet's transactions",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:wallet_id, "Public id of the wallet")
      | OpenApiSchema.page_parameters()
    ],
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response(
           "A page of transactions, newest first",
           OpenApi.TransactionCollection
         )}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:partner_index,
    operation_id: "listPartnerTransactions",
    summary: "List the partner's transactions",
    description:
      "Every transaction of the partner, newest first, with the member accounts " <>
        "they touch, those accounts' wallets, and their members as the partner " <>
        "enrolled them, with their customer reference and name.",
    parameters: [OpenApiSchema.partner_parameter() | OpenApiSchema.page_parameters()],
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response(
           "A page of transactions, newest first",
           OpenApi.PartnerTransactionCollection
         )}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 406])
  )

  operation(:show,
    operation_id: "fetchTransaction",
    summary: "Fetch a transaction",
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the transaction")
    ],
    security: OpenApiSchema.security(),
    responses:
      [
        {200,
         OpenApiSchema.response(
           "The transaction and its member accounts",
           OpenApi.TransactionDocument
         )}
      ] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  @spec earn(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def earn(conn, params), do: move(conn, params, &Ledger.earn_points/3)

  @spec redeem(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def redeem(conn, params), do: move(conn, params, &Ledger.redeem_points/3)

  @spec reverse(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def reverse(conn, params) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attrs} <- Params.reversal(params, idempotency_keys(conn)),
         {:ok, transaction} <-
           Ledger.reverse_transaction(conn.assigns.partner_id, attrs, conn.assigns.actor) do
      send_created(conn, transaction)
    else
      error -> send_error(conn, error)
    end
  end

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"wallet_id" => wallet_id}) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Ledger.list_transactions(conn.assigns.partner_id, wallet_id, page) do
      Response.send_document(conn, 200, JSON.index(listing))
    else
      error -> send_error(conn, error)
    end
  end

  @spec partner_index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def partner_index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Ledger.list_partner_transactions(conn.assigns.partner_id, page) do
      Response.send_document(conn, 200, JSON.partner_index(listing, members(conn, listing)))
    else
      error -> send_error(conn, error)
    end
  end

  # The members the transactions lead to, as the partner enrolled them (D50).
  defp members(conn, %{entries: transactions}) do
    partner_id = conn.assigns.partner_id
    member_ids = JSON.member_ids(transactions)

    MemberJSON.included_members(
      Members.list_members_by_ids(partner_id, member_ids),
      Ledger.list_wallets_by_members(partner_id, member_ids)
    )
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, transaction} <- Ledger.fetch_transaction(conn.assigns.partner_id, id) do
      Response.send_document(conn, 200, JSON.show(transaction))
    else
      error -> send_error(conn, error)
    end
  end

  defp move(conn, params, action) do
    with :ok <- Query.none(conn.query_params),
         {:ok, attrs} <- Params.movement(params, idempotency_keys(conn)),
         {:ok, transaction} <- action.(conn.assigns.partner_id, attrs, conn.assigns.actor) do
      send_created(conn, transaction)
    else
      error -> send_error(conn, error)
    end
  end

  defp idempotency_keys(conn), do: get_req_header(conn, "idempotency-key")

  defp send_created(conn, transaction) do
    conn
    |> put_resp_header("location", JSON.path(transaction.public_id))
    |> Response.send_document(201, JSON.show(transaction))
  end

  defp send_error(conn, {:error, {:invalid, %{idempotency_key: _code}}}) do
    error =
      Error.new(400,
        code: "invalid_idempotency_key",
        detail: "Idempotency-Key must have 1 to 255 printable ASCII characters",
        header: "Idempotency-Key"
      )

    Response.send_errors(conn, 400, [error])
  end

  defp send_error(conn, {:error, {:invalid, errors}}) do
    errors =
      for {field, code} <- errors do
        attribute = Params.attribute_name(field)
        Error.invalid_attribute(attribute, code, invalid_detail(attribute, code))
      end

    Response.send_errors(conn, 422, errors)
  end

  defp send_error(conn, {:error, :idempotency_key_missing}) do
    error =
      Error.new(400,
        code: "idempotency_key_missing",
        detail: "actions that move points require an Idempotency-Key header",
        header: "Idempotency-Key"
      )

    Response.send_errors(conn, 400, [error])
  end

  defp send_error(conn, {:error, :program_not_found}),
    do: send_attribute_error(conn, "unknown_currency", "currency", "no program has this currency")

  defp send_error(conn, {:error, :unknown_reason}),
    do: send_attribute_error(conn, "unknown_reason", "reason", "no reversal reason has this code")

  defp send_error(conn, {:error, reason})
       when reason in [
              :idempotency_key_reused,
              :insufficient_balance,
              :already_reversed,
              :not_reversible
            ] do
    error = Error.new(422, code: Atom.to_string(reason), detail: rule_detail(reason))
    Response.send_errors(conn, 422, [error])
  end

  defp send_error(conn, {:error, reason})
       when reason in [:wallet_not_found, :transaction_not_found],
       do: Response.send_common_error(conn, :not_found)

  defp send_error(conn, {:error, :client_generated_id}) do
    error =
      Error.new(403, code: "client_generated_id", detail: "the server generates transaction ids")

    Response.send_errors(conn, 403, [error])
  end

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp send_attribute_error(conn, code, attribute, detail) do
    Response.send_errors(conn, 422, [Error.invalid_attribute(attribute, code, detail)])
  end

  defp invalid_detail(attribute, :required), do: "#{attribute} is required"
  defp invalid_detail(attribute, :not_positive), do: "#{attribute} must be greater than zero"

  defp invalid_detail(attribute, :too_large),
    do: "#{attribute} is larger than #{LoyaltyEngine.Ledger.max_amount()}"

  defp invalid_detail(attribute, :too_long), do: "#{attribute} is longer than 255 characters"
  defp invalid_detail(attribute, :invalid_format), do: "#{attribute} has an invalid format"

  defp rule_detail(:idempotency_key_reused),
    do: "the Idempotency-Key was already used for another request"

  defp rule_detail(:insufficient_balance), do: "the balance does not cover the amount"
  defp rule_detail(:already_reversed), do: "the transaction was already reversed"
  defp rule_detail(:not_reversible), do: "a reversal cannot be reversed"
end
