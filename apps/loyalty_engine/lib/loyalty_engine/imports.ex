defmodule LoyaltyEngine.Imports do
  @moduledoc """
  Public facade of the imports context (D68), which takes a partner's file of
  customers and operations on them. Accepting a file stores its rows as
  pending, and `Imports.Pipeline` applies its customers through the `Members`
  facade and then its operations through the `Ledger` facade.
  """

  use Boundary,
    deps: [
      LoyaltyEngine.Audit,
      LoyaltyEngine.Infrastructure,
      LoyaltyEngine.Ledger,
      LoyaltyEngine.Members
    ],
    exports: [Import, PipelineSupervisor, Ports.CompletionNotifier]

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.ImportFile
  alias LoyaltyEngine.Imports.Ports.ImportHistory
  alias LoyaltyEngine.Imports.UseCases.AcceptFile
  alias LoyaltyEngine.Imports.UseCases.ReviewImports

  @typedoc "The imports of a page, their total number, and the page."
  @type listing :: ReviewImports.listing()

  @typedoc "The rows of a page, their total number, the page, and their import."
  @type row_listing :: ReviewImports.row_listing()

  @doc """
  Reads a partner's JSON Lines file, or rejects it whole, without the database.
  Only the file's shape is checked: a value that breaks a rule of the members
  or the ledger is the outcome of its row.
  """
  @spec read_file(binary()) :: {:ok, [ImportFile.row()]} | {:error, ImportFile.error()}
  defdelegate read_file(content), to: ImportFile, as: :parse

  @doc """
  Accepts the rows of a partner's file, as `read_file/1` gives them, uploaded
  by the actor, as an import with its rows pending, and records the actor's
  `import_created`.
  """
  @spec accept_file(Ecto.UUID.t(), [ImportFile.row()], Actor.identified()) :: {:ok, Import.t()}
  defdelegate accept_file(partner_id, rows, actor), to: AcceptFile, as: :call

  @doc """
  Lists a page of the partner's imports with their progress, newest first, as
  `Page.new/1` validates it.
  """
  @spec list_imports(Ecto.UUID.t(), term()) :: {:ok, listing()} | {:error, :invalid_page}
  defdelegate list_imports(partner_id, page), to: ReviewImports, as: :list

  @doc "The partner's import of a public id, with its progress."
  @spec fetch_import(Ecto.UUID.t(), term()) :: {:ok, Import.t()} | {:error, :not_found}
  defdelegate fetch_import(partner_id, public_id), to: ReviewImports, as: :fetch

  @doc """
  Lists a page of the rows of the partner's import, in the order of its file:
  all of them, or with `%{status: status}` those of a status.
  """
  @spec list_rows(Ecto.UUID.t(), term(), ImportHistory.row_filter(), term()) ::
          {:ok, row_listing()} | {:error, :not_found | :invalid_page}
  defdelegate list_rows(partner_id, public_id, filter, page), to: ReviewImports

  @doc "The size of the largest file, in bytes."
  @spec max_bytes() :: pos_integer()
  defdelegate max_bytes(), to: ImportFile

  @doc "The number of lines of the longest file."
  @spec max_lines() :: pos_integer()
  defdelegate max_lines(), to: ImportFile

  @doc "The size of the longest line of a file, in bytes."
  @spec max_line_bytes() :: pos_integer()
  defdelegate max_line_bytes(), to: ImportFile
end
