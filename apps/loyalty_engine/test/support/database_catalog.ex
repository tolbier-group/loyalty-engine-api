defmodule LoyaltyEngine.DatabaseCatalog do
  @moduledoc """
  Reads the migrated database's catalog of the contexts' schemas, every one
  but `oban` and `public` (D69), into the shape of
  `LoyaltyEngine.DataModelDocument.tables/1`: each table's columns, with
  their type, nullability, and key, its indexes, and its rules, the check
  constraints and the triggers.
  """

  alias LoyaltyEngine.DataModelDocument
  alias LoyaltyEngine.Infrastructure.Repo

  @schemas_outside_the_model ["oban", "public", "pg_catalog", "information_schema", "pg_toast"]

  @spec tables() :: %{String.t() => DataModelDocument.table()}
  def tables do
    keys = keys()
    indexes = names_by_table(indexes_query())
    rules = names_by_table(rules_query())

    columns()
    |> Enum.group_by(fn [table | _] -> table end, fn [table, name, type, not_null] ->
      {name, %{type: type(type), null: not not_null, key: Map.get(keys, {table, name}, "—")}}
    end)
    |> Map.new(fn {table, columns} ->
      {table,
       %{
         entity: nil,
         columns: Map.new(columns),
         indexes: Map.get(indexes, table, []),
         rules: Map.get(rules, table, [])
       }}
    end)
  end

  # Writes a column's type as the document does: a timestamp without its
  # precision and zone, and character varying as varchar.
  defp type("timestamp" <> _), do: "timestamp"
  defp type("character varying" <> length), do: "varchar" <> length
  defp type(type), do: type

  defp columns do
    query!("""
    SELECT n.nspname || '.' || c.relname, a.attname,
           format_type(a.atttypid, a.atttypmod), a.attnotnull
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
      AND n.nspname <> ALL($1)
    ORDER BY 1, a.attnum
    """)
  end

  # The key of each column, as the document writes it: `PK`, `UK` for a
  # unique index of the column alone, or of its lowercase, and
  # `FK \`schema.table.column\``, with `cascade` when a delete cascades.
  defp keys do
    primary =
      for [table, column] <- query!(primary_keys_query()),
          into: %{},
          do: {{table, column}, ["PK"]}

    foreign =
      for [table, column, target, cascade] <- query!(foreign_keys_query()), into: %{} do
        {{table, column}, ["FK `#{target}`" <> if(cascade, do: " cascade", else: "")]}
      end

    unique =
      for [table, column] <- query!(unique_query()), into: %{}, do: {{table, column}, ["UK"]}

    [primary, foreign, unique]
    |> Enum.reduce(%{}, fn keys, acc -> Map.merge(acc, keys, fn _, a, b -> a ++ b end) end)
    |> Map.new(fn {column, parts} -> {column, key(parts)} end)
  end

  # A primary key is also unique; the document writes it only as `PK`.
  defp key(parts) do
    if "PK" in parts, do: "PK", else: Enum.join(parts, ", ")
  end

  defp primary_keys_query do
    """
    SELECT n.nspname || '.' || c.relname, a.attname
    FROM pg_constraint con
    JOIN pg_class c ON c.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = ANY(con.conkey)
    WHERE con.contype = 'p' AND n.nspname <> ALL($1)
    """
  end

  defp foreign_keys_query do
    """
    SELECT n.nspname || '.' || c.relname, a.attname,
           fn.nspname || '.' || fc.relname || '.' || fa.attname,
           con.confdeltype = 'c'
    FROM pg_constraint con
    JOIN pg_class c ON c.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = con.conkey[1]
    JOIN pg_class fc ON fc.oid = con.confrelid
    JOIN pg_namespace fn ON fn.oid = fc.relnamespace
    JOIN pg_attribute fa ON fa.attrelid = fc.oid AND fa.attnum = con.confkey[1]
    WHERE con.contype = 'f' AND n.nspname <> ALL($1)
    """
  end

  # A unique index of one column, or of its lowercase, without a condition.
  defp unique_query do
    """
    SELECT n.nspname || '.' || c.relname,
           coalesce(a.attname,
                    substring(pg_get_indexdef(i.indexrelid, 1, true) FROM '^lower\\((\\w+)\\)$'))
    FROM pg_index i
    JOIN pg_class c ON c.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = i.indkey[0] AND i.indkey[0] <> 0
    WHERE i.indisunique AND NOT i.indisprimary AND i.indnatts = 1
      AND i.indpred IS NULL AND n.nspname <> ALL($1)
    """
  end

  defp indexes_query do
    """
    SELECT schemaname || '.' || tablename, indexname
    FROM pg_indexes WHERE schemaname <> ALL($1)
    """
  end

  # The check constraints and exclusion constraints, and the triggers: a
  # constraint trigger counts once, as its trigger.
  defp rules_query do
    """
    SELECT n.nspname || '.' || c.relname, con.conname
    FROM pg_constraint con
    JOIN pg_class c ON c.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE con.contype IN ('c', 'x') AND n.nspname <> ALL($1)
    UNION ALL
    SELECT n.nspname || '.' || c.relname, t.tgname
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE NOT t.tgisinternal AND n.nspname <> ALL($1)
    """
  end

  defp names_by_table(sql) do
    sql
    |> query!()
    |> Enum.group_by(&hd/1, &List.last/1)
    |> Map.new(fn {table, names} -> {table, Enum.sort(names)} end)
  end

  defp query!(sql), do: Repo.query!(sql, [@schemas_outside_the_model]).rows
end
