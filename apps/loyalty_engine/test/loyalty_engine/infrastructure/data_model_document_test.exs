defmodule LoyaltyEngine.Infrastructure.DataModelDocumentTest do
  # The printable data model, docs/data-model/, follows the migrations: a
  # migration that changes the model fails here until the document and its
  # diagram describe it (step 11.24 published them).
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.DatabaseCatalog
  alias LoyaltyEngine.DataModelDocument

  setup do
    %{
      database: DatabaseCatalog.tables(),
      document: DataModelDocument.tables(File.read!(DataModelDocument.document_path()))
    }
  end

  test "[BE_11_25] documents every table of the database, and no other",
       %{database: database, document: document} do
    assert missing(database, document) == []
    assert missing(document, database) == []
  end

  test "[BE_11_25] documents each column with its type, nullability, and key",
       %{database: database, document: document} do
    assert column_differences(database, document) == []
  end

  test "[BE_11_25] documents each table's indexes and rules",
       %{database: database, document: document} do
    differences =
      for {name, table} <- database,
          documented = document[name],
          part <- [:indexes, :rules],
          table[part] != documented[part],
          do:
            "#{name} #{part}: database #{inspect(table[part])}, document #{inspect(documented[part])}"

    assert differences == []
  end

  test "[BE_11_25] draws every table in the diagram, with its columns",
       %{database: database, document: document} do
    diagram = DataModelDocument.diagram(File.read!(DataModelDocument.diagram_path()))

    boxes = Map.new(document, fn {name, table} -> {name, box(name, table.entity)} end)

    differences =
      for {name, table} <- database,
          box = boxes[name],
          difference <- diagram_differences(name, table, box, diagram),
          do: difference

    assert differences == []
    assert Enum.sort(Map.keys(diagram) -- Map.values(boxes)) == []
  end

  defp missing(tables, others),
    do: tables |> Map.keys() |> Enum.reject(&Map.has_key?(others, &1)) |> Enum.sort()

  defp column_differences(database, document) do
    for {name, table} <- database,
        documented = document[name],
        column <-
          Enum.sort(Map.keys(table.columns) ++ Map.keys(documented.columns)) |> Enum.dedup(),
        table.columns[column] != documented.columns[column],
        do:
          "#{name}.#{column}: database #{inspect(table.columns[column])}, " <>
            "document #{inspect(documented.columns[column])}"
  end

  # A table's box: its entity, without the context that qualifies it in the
  # document, in the frame of its context.
  defp box(name, entity) do
    [schema, _table] = String.split(name, ".")
    {String.capitalize(schema), entity |> String.split(".") |> List.last()}
  end

  defp diagram_differences(name, table, box, diagram) do
    case diagram do
      %{^box => drawn} ->
        for column <- Enum.sort(Map.keys(table.columns) ++ Map.keys(drawn)) |> Enum.dedup(),
            drawn_column(table.columns[column]) != drawn[column],
            do:
              "#{name}.#{column}: database #{inspect(drawn_column(table.columns[column]))}, " <>
                "diagram #{inspect(drawn[column])}"

      %{} ->
        ["#{name}: no box #{inspect(box)} in the diagram"]
    end
  end

  # The diagram writes a type without its length, such as varchar, and only
  # the kind of a key: PK, UK, FK, or FK and UK.
  defp drawn_column(nil), do: nil

  defp drawn_column(%{type: type, key: key} = column) do
    kinds = for kind <- ["PK", "FK", "UK"], String.contains?(key, kind), do: kind
    %{column | type: String.replace(type, ~r/\(\d+\)$/, ""), key: Enum.join(kinds, ", ")}
  end
end
