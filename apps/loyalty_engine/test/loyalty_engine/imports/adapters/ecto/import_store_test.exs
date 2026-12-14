defmodule LoyaltyEngine.Imports.Adapters.Ecto.ImportStoreTest do
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Imports.Adapters.Ecto.ImportStore
  alias LoyaltyEngine.Imports.Import
  alias LoyaltyEngine.Imports.Row
  alias LoyaltyEngine.Infrastructure.Page
  alias LoyaltyEngine.QueryLog
  alias LoyaltyEngine.SqlConstraints

  @partner "00000000-0000-4000-8000-000000000001"

  defp new_import(total_rows) do
    email = "importer#{System.unique_integer([:positive])}@example.com"
    actor = {:user, SqlConstraints.insert_user!(email), email}

    Import.new(@partner, actor, total_rows)
  end

  defp row(line) do
    %{line: line, record: :operation, customer_reference: "C-1", data: %{amount: line}}
  end

  test "[BE_10_2] stores an import and its rows, pending" do
    assert {:ok, %Import{id: id, public_id: public_id}} =
             ImportStore.insert_import(new_import(2), [row(1), row(2)])

    assert %Import{id: ^id, status: :processing, total_rows: 2} =
             Repo.get_by!(Import, public_id: public_id)

    assert [
             %Row{
               line: 1,
               record: :operation,
               customer_reference: "C-1",
               data: %{"amount" => 1},
               status: :pending,
               reason: nil
             },
             %Row{line: 2}
           ] = Repo.all(from r in Row, where: r.import_id == ^id, order_by: r.id)
  end

  test "[BE_10_2] stores a file of many rows and an amount larger than a bigint" do
    rows = [%{row(1) | data: %{amount: 10 ** 30}} | Enum.map(2..12_000, &row/1)]

    assert {:ok, %Import{id: id}} = ImportStore.insert_import(new_import(12_000), rows)
    assert Repo.aggregate(from(r in Row, where: r.import_id == ^id), :count) == 12_000
  end

  test "[BE_10_2] the database rejects an import without an actor and a failed row without a reason" do
    assert SqlConstraints.error_code(
             "INSERT INTO imports.imports " <>
               "(public_id, partner_id, total_rows, actor_label, inserted_at, updated_at) " <>
               "VALUES (gen_random_uuid(), $1, 1, 'nobody', now(), now())",
             [Ecto.UUID.dump!(@partner)]
           ) == :check_violation

    {:ok, %Import{id: id}} = ImportStore.insert_import(new_import(1), [row(1)])

    assert SqlConstraints.error_code(
             "UPDATE imports.rows SET status = 'failed' WHERE import_id = $1",
             [id]
           ) == :check_violation
  end

  describe "the rows as a queue" do
    defp customer(line) do
      %{line: line, record: :customer, customer_reference: "C-#{line}", data: %{name: "Ada"}}
    end

    defp insert!(rows) do
      {:ok, import} = ImportStore.insert_import(new_import(length(rows)), rows)
      import
    end

    defp pending(limit, except) do
      {:ok, rows} = ImportStore.list_pending(limit, except)
      rows
    end

    test "[BE_10_3] lists the pending customers with their import, oldest first" do
      insert!([customer(1), customer(2), customer(3), row(4)])

      assert [
               %Row{line: 1, data: %{"name" => "Ada"}, import: %Import{partner_id: @partner}},
               %Row{line: 2} = second,
               %Row{line: 3}
             ] = pending(10, [])

      assert [%Row{line: 1}, %Row{line: 3}] = pending(10, [second.id])
      assert [%Row{line: 1}] = pending(1, [])
    end

    test "[BE_10_3] settles rows, which are no longer pending" do
      import = insert!([customer(1), customer(2), customer(3)])
      [first, second, third] = pending(10, [])

      assert {:ok, _completed} =
               ImportStore.settle([{first, :applied}, {second, {:failed, "email_mismatch"}}])

      assert [%Row{id: id}] = pending(10, [])
      assert id == third.id

      assert [{:applied, nil}, {:failed, "email_mismatch"}, {:pending, nil}] =
               Repo.all(
                 from r in Row,
                   where: r.import_id == ^import.id,
                   order_by: r.line,
                   select: {r.status, r.reason}
               )
    end

    test "[BE_10_3] keeps the outcome of a row already settled" do
      insert!([customer(1)])
      [row] = pending(1, [])

      {:ok, _completed} = ImportStore.settle([{row, :applied}])
      {:ok, _completed} = ImportStore.settle([{row, {:failed, "internal_error"}}])

      assert %Row{status: :applied, reason: nil} = Repo.get!(Row, row.id)
    end
  end

  describe "the operations of the queue" do
    test "[BE_10_4] wait while a customer of their import is pending, and only of theirs" do
      insert!([customer(1), row(2)])
      free = insert!([row(1)])

      assert [%Row{line: 1, record: :customer} = customer, %Row{record: :operation} = other] =
               pending(10, [])

      assert other.import_id == free.id

      # A customer taken from the queue is pending until it settles.
      assert [%Row{id: id}] = pending(10, [customer.id])
      assert id == other.id

      {:ok, _completed} = ImportStore.settle([{customer, {:failed, "email_required"}}])
      assert [%Row{line: 2, record: :operation}, %Row{line: 1}] = pending(10, [])
    end

    test "[BE_10_4] settle with their transaction" do
      insert!([row(1)])
      [row] = pending(1, [])
      SqlConstraints.insert_transaction!("import-store-test")

      %{rows: [[transaction_id]]} =
        Repo.query!("SELECT public_id FROM ledger.transactions WHERE idempotency_key = $1", [
          "import-store-test"
        ])

      transaction_id = Ecto.UUID.load!(transaction_id)
      {:ok, _completed} = ImportStore.settle([{row, {:applied, transaction_id}}])

      assert %Row{status: :applied, transaction_id: ^transaction_id} = Repo.get!(Row, row.id)
    end

    test "[BE_10_4] the database rejects an applied operation without its transaction" do
      %Import{id: id} = insert!([row(1)])

      assert SqlConstraints.error_code(
               "UPDATE imports.rows SET status = 'applied' WHERE import_id = $1",
               [id]
             ) == :check_violation
    end
  end

  test "[BE_10_4] an import is completed when its last row settles, and no other is" do
    import = insert!([customer(1), customer(2)])
    other = insert!([customer(1)])
    [first, second, _other] = pending(10, [])

    {:ok, _completed} = ImportStore.settle([{first, :applied}])
    assert Repo.get!(Import, import.id).status == :processing

    {:ok, _completed} = ImportStore.settle([{second, {:failed, "email_mismatch"}}])
    assert %Import{status: :completed, updated_at: updated_at} = Repo.get!(Import, import.id)
    assert DateTime.after?(updated_at, import.updated_at)
    assert Repo.get!(Import, other.id).status == :processing
  end

  describe "the history of a partner" do
    defp page(number, size), do: %Page{number: number, size: size}

    test "[BE_10_5] lists its imports, newest first a page at a time, with their progress" do
      old = insert!([customer(1), customer(2), customer(3)])
      new = insert!([customer(1)])
      [first, second | _rest] = pending(10, [])

      {:ok, _completed} =
        ImportStore.settle([{first, :applied}, {second, {:failed, "email_mismatch"}}])

      assert %{entries: [%Import{applied_rows: 0, failed_rows: 0} = listed], total: 2} =
               ImportStore.list_imports(@partner, page(1, 1))

      assert listed.id == new.id

      assert %{entries: [%Import{applied_rows: 1, failed_rows: 1, total_rows: 3} = listed]} =
               ImportStore.list_imports(@partner, page(2, 1))

      assert listed.id == old.id
      assert %{entries: [], total: 0} = ImportStore.list_imports(Ecto.UUID.generate(), page(1, 9))
    end

    test "[BE_10_5] has an import of its own with its progress, and not another's" do
      %Import{id: id, public_id: public_id} = insert!([customer(1), customer(2)])
      [row, _other] = pending(10, [])
      {:ok, _completed} = ImportStore.settle([{row, :applied}])

      assert {:ok, %Import{id: ^id, applied_rows: 1, failed_rows: 0}} =
               ImportStore.fetch_import(@partner, public_id)

      assert ImportStore.fetch_import(Ecto.UUID.generate(), public_id) == {:error, :not_found}
      assert ImportStore.fetch_import(@partner, Ecto.UUID.generate()) == {:error, :not_found}
    end
  end

  test "[BE_10_6] settling the last rows of an import returns it once, with its totals" do
    import = insert!([customer(1), customer(2), customer(3)])
    insert!([customer(1)])
    [first, second, third, _other] = pending(10, [])

    assert ImportStore.settle([{first, :applied}]) == {:ok, []}

    last = [{second, {:failed, "email_mismatch"}}, {third, :applied}]
    assert {:ok, [%Import{status: :completed} = completed]} = ImportStore.settle(last)

    assert completed.id == import.id
    assert %Import{total_rows: 3, applied_rows: 2, failed_rows: 1} = completed
    assert ImportStore.settle(last) == {:ok, []}
  end

  describe "the progress of an import" do
    test "[BE_10_12] is read without its rows" do
      import = insert!([customer(1), customer(2)])
      [row, _other] = pending(10, [])
      {:ok, _completed} = ImportStore.settle([{row, :applied}])

      sources =
        QueryLog.sources(fn ->
          ImportStore.fetch_import(@partner, import.public_id)
          ImportStore.list_imports(@partner, page(1, 9))
        end)

      assert Enum.uniq(sources) == ["imports"]

      # A page of rows reads only its own.
      sources = QueryLog.sources(fn -> ImportStore.list_rows(import, %{}, page(1, 1)) end)
      assert sources == ["rows"]
    end

    test "[BE_10_12] counts a row settled twice once" do
      import = insert!([customer(1), customer(2)])
      [row, _other] = pending(10, [])

      assert ImportStore.settle([{row, :applied}]) == {:ok, []}
      assert ImportStore.settle([{row, :applied}]) == {:ok, []}
      assert ImportStore.settle([{row, {:failed, "internal_error"}}]) == {:ok, []}

      assert %Import{status: :processing, applied_rows: 1, failed_rows: 0} =
               Repo.get!(Import, import.id)
    end

    test "[BE_10_12] counts the rows of each import that settle together" do
      one = insert!([customer(1), customer(2)])
      other = insert!([customer(1)])
      [first, second, third] = pending(10, [])
      failed = {:failed, "email_mismatch"}

      assert {:ok, [%Import{id: id}]} =
               ImportStore.settle([{third, failed}, {first, :applied}])

      assert id == other.id
      assert %Import{applied_rows: 1, failed_rows: 0} = Repo.get!(Import, one.id)
      assert %Import{applied_rows: 0, failed_rows: 1} = Repo.get!(Import, other.id)

      assert {:ok, [%Import{status: :completed, applied_rows: 1, failed_rows: 1}]} =
               ImportStore.settle([{second, failed}])
    end

    test "[BE_10_12] cannot be of more rows than it has" do
      %Import{id: id} = insert!([customer(1)])

      assert SqlConstraints.error_code(
               "UPDATE imports.imports SET applied_rows = 2 WHERE id = $1",
               [id]
             ) ==
               :check_violation
    end

    test "[BE_10_12] lists an import's rows by line, all or those of a status" do
      import = insert!([customer(1), customer(2), row(3)])
      insert!([customer(1)])
      [_first, second | _rest] = pending(10, [])
      {:ok, _completed} = ImportStore.settle([{second, {:failed, "email_mismatch"}}])
      {:ok, import} = ImportStore.fetch_import(@partner, import.public_id)

      assert %{entries: [%Row{line: 1}, %Row{line: 2}], total: 3} =
               ImportStore.list_rows(import, %{}, page(1, 2))

      assert %{entries: [%Row{line: 3, record: :operation}], total: 3} =
               ImportStore.list_rows(import, %{}, page(2, 2))

      assert %{entries: [%Row{line: 2, reason: "email_mismatch"}], total: 1} =
               ImportStore.list_rows(import, %{status: :failed}, page(1, 9))

      assert %{entries: [], total: 0} =
               ImportStore.list_rows(import, %{status: :applied}, page(1, 9))

      assert %{entries: [%Row{line: 1}, %Row{line: 3}], total: 2} =
               ImportStore.list_rows(import, %{status: :pending}, page(1, 9))
    end
  end
end
