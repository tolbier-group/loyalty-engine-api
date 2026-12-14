defmodule LoyaltyEngine.Imports.UseCases.AcceptFile do
  @moduledoc """
  Use case that accepts a partner's file as an import, with its rows pending
  (D68).
  """

  alias LoyaltyEngine.Audit.Actor
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.ImportFile
  alias LoyaltyEngine.Imports.Ports.ImportRecorder
  alias LoyaltyEngine.Infrastructure.Config

  @doc "Stores the import through the `import_recorder` configured for `LoyaltyEngine.Imports`."
  @spec call(Ecto.UUID.t(), [ImportFile.row()], Actor.identified()) :: {:ok, Import.t()}
  def call(partner_id, rows, actor) do
    partner_id
    |> Import.new(actor, length(rows))
    |> import_recorder().insert_import(rows)
  end

  @spec import_recorder() :: ImportRecorder.t()
  defp import_recorder, do: Config.fetch!(LoyaltyEngine.Imports, :import_recorder)
end
