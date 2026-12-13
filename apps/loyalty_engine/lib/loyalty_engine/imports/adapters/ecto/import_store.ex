defmodule LoyaltyEngine.Imports.Adapters.Ecto.ImportStore do
  @moduledoc """
  Ecto adapter that stores the imports and their rows (D68), which implements
  the `ImportRecorder`, `RowQueue`, and `ImportHistory` ports.
  """

  @behaviour LoyaltyEngine.Imports.Ports.ImportHistory
  @behaviour LoyaltyEngine.Imports.Ports.ImportRecorder
  @behaviour LoyaltyEngine.Imports.Ports.RowQueue

  require Logger

  import Ecto.Query, only: [from: 2, where: 3]

  alias LoyaltyEngine.Imports.Adapters.Postgres.RowArrivals
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.ImportFile
  alias LoyaltyEngine.Imports.Outcome
  alias LoyaltyEngine.Imports.Ports.ImportHistory
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.Infrastructure.Repo

  # PostgreSQL takes at most 65,535 parameters in a statement, and a row has 5.
  @rows_per_insert 5_000

  @impl true
  @spec insert_import(Import.t(), [ImportFile.row()]) :: {:ok, Import.t()}
  def insert_import(%Import{} = import, rows) do
    Repo.transact(fn ->
      stored = Repo.insert!(import)

      rows
      |> Stream.map(&Map.put(&1, :import_id, stored.id))
      |> Stream.chunk_every(@rows_per_insert)
      |> Enum.each(&Repo.insert_all(Row, &1))

      # Delivered when the transaction commits, and never if it rolls back.
      Repo.query!("SELECT pg_notify($1, '')", [RowArrivals.channel()])
      {:ok, stored}
    end)
  end

  @impl true
  @spec list_pending(pos_integer(), [pos_integer()]) ::
          {:ok, [Row.t()]} | {:error, :unavailable}
  def list_pending(limit, except) do
    {:ok,
     Repo.all(
       from r in Row,
         as: :row,
         join: i in assoc(r, :import),
         where: r.status == :pending and r.id not in ^except,
         where: r.record == :customer or not exists(pending_customers()),
         order_by: r.id,
         limit: ^limit,
         preload: [import: i]
     )}
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.error("could not read the pending import rows: " <> Exception.message(error))
      {:error, :unavailable}
  end

  # The customers still pending of the import of a row.
  defp pending_customers do
    from c in Row,
      where:
        c.import_id == parent_as(:row).import_id and c.status == :pending and
          c.record == :customer,
      select: 1
  end

  @impl true
  @spec settle([{Row.t(), Outcome.t()}]) :: {:ok, [Import.t()]}
  def settle(outcomes) do
    Repo.transact(fn ->
      settled = outcomes |> Enum.map(&values/1) |> settle_rows()
      {:ok, settled |> count_settled() |> Enum.flat_map(&complete/1)}
    end)
  end

  defp values({%Row{id: id}, :applied}), do: values(id, "applied", nil, nil)

  defp values({%Row{id: id}, {:applied, transaction_id}}),
    do: values(id, "applied", nil, transaction_id)

  defp values({%Row{id: id}, {:failed, reason}}), do: values(id, "failed", reason, nil)

  defp values(id, status, reason, transaction_id),
    do: %{id: id, status: status, reason: reason, transaction_id: transaction_id}

  # Returns the import and the status of each row that was pending.
  defp settle_rows(values) do
    types = %{id: :integer, status: :string, reason: :string, transaction_id: Ecto.UUID}

    {_count, settled} =
      Repo.update_all(
        from(r in Row,
          join: v in values(values, types),
          on: v.id == r.id,
          where: r.status == :pending,
          update: [set: [status: v.status, reason: v.reason, transaction_id: v.transaction_id]],
          select: {r.import_id, r.status}
        ),
        []
      )

    settled
  end

  # Adds the rows settled to their imports, which it returns. Each stays locked,
  # so of two processes that settle the last rows of one, the second sees those
  # of the first, and in order, so neither waits for the other for ever.
  defp count_settled(settled) do
    settled
    |> Enum.group_by(fn {import_id, _status} -> import_id end, fn {_id, status} -> status end)
    |> Enum.sort()
    |> Enum.map(fn {import_id, statuses} -> add_rows(import_id, Enum.frequencies(statuses)) end)
  end

  defp add_rows(import_id, counts) do
    {1, [import]} =
      Repo.update_all(
        from(i in Import, where: i.id == ^import_id, select: i),
        inc: [
          applied_rows: Map.get(counts, :applied, 0),
          failed_rows: Map.get(counts, :failed, 0)
        ]
      )

    import
  end

  # The import, if it is completed.
  defp complete(import) do
    case Import.count_rows(import, :pending) do
      0 -> [import |> Ecto.Changeset.change(status: :completed) |> Repo.update!()]
      _pending -> []
    end
  end

  @impl true
  @spec list_imports(Ecto.UUID.t(), Page.t()) :: Page.result(Import.t())
  def list_imports(partner_id, page) do
    query = from i in Import, where: i.partner_id == ^partner_id

    %{entries: list_page(query, [desc: :id], page), total: Repo.aggregate(query, :count)}
  end

  @impl true
  @spec fetch_import(Ecto.UUID.t(), Ecto.UUID.t()) :: {:ok, Import.t()} | {:error, :not_found}
  def fetch_import(partner_id, public_id) do
    case Repo.get_by(Import, partner_id: partner_id, public_id: public_id) do
      nil -> {:error, :not_found}
      import -> {:ok, import}
    end
  end

  @impl true
  @spec list_rows(Import.t(), ImportHistory.row_filter(), Page.t()) :: Page.result(Row.t())
  def list_rows(%Import{id: id} = import, filter, page) do
    query = from(r in Row, where: r.import_id == ^id)

    %{
      entries: query |> filter_rows(filter) |> list_page([asc: :line], page),
      total: count_rows(import, filter)
    }
  end

  defp filter_rows(query, %{status: status}), do: where(query, [r], r.status == ^status)
  defp filter_rows(query, _filter), do: query

  # The import keeps the counts, so a page counts none of the rows.
  defp count_rows(import, %{status: status}), do: Import.count_rows(import, status)
  defp count_rows(import, _filter), do: import.total_rows

  defp list_page(query, order, page) do
    Repo.all(from q in query, order_by: ^order, limit: ^page.size, offset: ^Page.offset(page))
  end
end
