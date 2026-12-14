defmodule LoyaltyEngineApi.Imports.Controller do
  @moduledoc """
  The imports of the current partner (D68): upload a file of its customers
  and operations, and follow it: list the imports, show the progress of one,
  and list what each of its rows did. The body of an upload is the file
  itself, in JSON Lines, which `JsonApi.ContentType` admits on its route alone.
  """

  use LoyaltyEngineApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias LoyaltyEngine.Imports
  alias LoyaltyEngineApi.Imports.JSON
  alias LoyaltyEngineApi.Imports.OpenApi
  alias LoyaltyEngineApi.JsonApi.Error
  alias LoyaltyEngineApi.JsonApi.OpenApiSchema
  alias LoyaltyEngineApi.JsonApi.Query
  alias LoyaltyEngineApi.JsonApi.Response

  tags(["Imports"])

  @media_type "application/jsonl"

  @row_statuses %{"pending" => :pending, "applied" => :applied, "failed" => :failed}

  operation(:index,
    operation_id: "listImports",
    summary: "List the partner's imports",
    description: "A page of the imports, newest first, with their progress.",
    parameters: [OpenApiSchema.partner_parameter() | OpenApiSchema.page_parameters()],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("A page of imports, newest first", OpenApi.ImportCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:show,
    operation_id: "getImport",
    summary: "Show the progress of an import",
    description: """
    The import, with how many of its rows are pending, applied, and failed. It
    is `completed` when none is pending, even if some failed.
    """,
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:id, "Public id of the import")
    ],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("The import", OpenApi.ImportDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:rows,
    operation_id: "listImportRows",
    summary: "List the rows of an import",
    description: """
    A page of the rows, in the order of the file: each with its line, its
    customer, the rest of its fields, and what it did: its status, the reason
    when it failed, and the transaction of an applied operation. With
    `filter[status]`, only those of a status; the pagination links keep it.
    """,
    parameters: [
      OpenApiSchema.partner_parameter(),
      OpenApiSchema.id_parameter(:import_id, "Public id of the import"),
      {:"filter[status]",
       [
         in: :query,
         description: "The status of the rows",
         schema: %OpenApiSpex.Schema{type: :string, enum: ["pending", "applied", "failed"]}
       ]}
      | OpenApiSchema.page_parameters()
    ],
    security: OpenApiSchema.security(),
    responses:
      [{200, OpenApiSchema.response("A page of rows", OpenApi.ImportRowCollection)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406])
  )

  operation(:create,
    operation_id: "createImport",
    summary: "Import a file of customers and operations",
    description: """
    Stores the rows of a JSON Lines file and applies them in the background,
    the customers before the operations, or rejects the file whole when a line
    is not valid or has over 10,000 bytes, a customer comes after an operation,
    or it is over the size or lines that `GET /api/v1/settings` gives, by
    default 10 MB and 50,000 lines. An `operationId` identifies an
    operation among the partner's, with 1 to 200 printable ASCII characters, so
    uploading it again applies nothing twice.
    """,
    parameters: [OpenApiSchema.partner_parameter(), OpenApiSchema.csrf_token_parameter()],
    security: OpenApiSchema.security(),
    request_body: {"A JSON Lines file", @media_type, OpenApi.ImportFile, required: true},
    responses:
      [{202, OpenApiSchema.response("The accepted import", OpenApi.ImportDocument)}] ++
        OpenApiSchema.errors([400, 401, 403, 404, 406, 413, 415, 422])
  )

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    with {:ok, page} <- Query.page(conn.query_params),
         {:ok, listing} <- Imports.list_imports(conn.assigns.partner_id, page) do
      Response.send_document(conn, 200, JSON.index(listing))
    else
      error -> send_error(conn, error)
    end
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    with :ok <- Query.none(conn.query_params),
         {:ok, import} <- Imports.fetch_import(conn.assigns.partner_id, id) do
      Response.send_document(conn, 200, JSON.show(import))
    else
      error -> send_error(conn, error)
    end
  end

  @spec rows(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rows(conn, %{"import_id" => id}) do
    with {:ok, page, filter} <- Query.page_and_filter(conn.query_params, :status),
         {:ok, row_filter} <- row_filter(filter),
         {:ok, listing} <- Imports.list_rows(conn.assigns.partner_id, id, row_filter, page) do
      Response.send_document(conn, 200, JSON.rows(listing, filter))
    else
      error -> send_error(conn, error)
    end
  end

  defp row_filter(%{status: status}) do
    case @row_statuses do
      %{^status => status} -> {:ok, %{status: status}}
      _other -> {:error, :bad_request}
    end
  end

  defp row_filter(_filter), do: {:ok, %{}}

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, _params) do
    # Every answer goes on the connection whose body is read.
    {file, conn} = read_file(conn)

    with :ok <- Query.none(conn.query_params),
         {:ok, content} <- file,
         # Read before accepting the file opens its transaction.
         {:ok, rows} <- Imports.read_file(content),
         {:ok, import} <- Imports.accept_file(conn.assigns.partner_id, rows, conn.assigns.actor) do
      Response.send_document(conn, 202, JSON.show(import))
    else
      error -> send_error(conn, error)
    end
  end

  defp read_file(conn) do
    case read_body(conn, length: Imports.max_bytes()) do
      {:ok, content, conn} -> {{:ok, content}, conn}
      {:more, _partial, conn} -> {{:error, :file_too_large}, conn}
      {:error, _reason} -> {{:error, :bad_request}, conn}
    end
  end

  defp send_error(conn, {:error, {:invalid_line, number, reason}}) do
    {code, detail} = line_error(reason)
    send_error(conn, 422, code, "line #{number}: #{detail}")
  end

  defp send_error(conn, {:error, :empty_file}),
    do: send_error(conn, 422, "empty_file", "the file has no lines")

  defp send_error(conn, {:error, :file_too_large}),
    do: send_error(conn, 413, "file_too_large", "the file is over #{Imports.max_bytes()} bytes")

  defp send_error(conn, {:error, :too_many_lines}),
    do: send_error(conn, 413, "too_many_lines", "the file has over #{Imports.max_lines()} lines")

  defp send_error(conn, {:error, reason}), do: Response.send_common_error(conn, reason)

  defp send_error(conn, status, code, detail),
    do: Response.send_errors(conn, status, [Error.new(status, code: code, detail: detail)])

  defp line_error(:invalid_json), do: {"invalid_json", "it is not a JSON object"}

  defp line_error(:line_too_long),
    do: {"line_too_long", "it is over #{Imports.max_line_bytes()} bytes"}

  defp line_error(:unknown_record),
    do: {"unknown_record", "its record is neither customer nor operation"}

  defp line_error(:customer_after_operation),
    do: {"customer_after_operation", "the customers come before the operations"}

  defp line_error({:invalid_field, field}),
    do: {"invalid_field", "#{field} is missing or has an invalid value"}
end
