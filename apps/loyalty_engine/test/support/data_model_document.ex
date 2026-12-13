defmodule LoyaltyEngine.DataModelDocument do
  @moduledoc """
  Reads the printable data model, `docs/data-model/data_model.md` and its
  draw.io diagram, into the shapes `LoyaltyEngine.DatabaseCatalog` reads from
  the database, so a test compares them.

  The document describes each table under a `#### Columns of
  \`schema.table\` (Entity)` heading, with a table of columns (`Column`,
  `Type`, `Null`, `Key`), and optionally one of indexes (`Index`) and one of
  rules (`Rule`). The diagram draws each table as a swimlane, named after the
  entity, in the frame of its context, with one line per column:
  `type name[?] [key]`, where `?` marks a nullable column.
  """

  @type column :: %{type: String.t(), null: boolean(), key: String.t()}
  @type table :: %{
          entity: String.t(),
          columns: %{String.t() => column()},
          indexes: [String.t()],
          rules: [String.t()]
        }
  @type diagram_column :: %{type: String.t(), null: boolean(), key: String.t()}

  @root Path.expand("../../../../docs/data-model", __DIR__)

  @spec document_path() :: Path.t()
  def document_path, do: Path.join(@root, "data_model.md")

  @spec diagram_path() :: Path.t()
  def diagram_path, do: Path.join(@root, "data_model.drawio")

  @doc "The tables of the document, by `schema.table`."
  @spec tables(String.t()) :: %{String.t() => table()}
  def tables(markdown) do
    markdown
    |> String.split("\n")
    |> sections()
    |> Map.new(fn {name, entity, lines} -> {name, table(entity, lines)} end)
  end

  @doc """
  The columns the diagram draws, by `{context frame, entity}`: the frame is
  the schema's name, capitalized, and the entity the last part of the
  document's entity name.
  """
  @spec diagram(String.t()) :: %{{String.t(), String.t()} => %{String.t() => diagram_column()}}
  def diagram(xml) do
    fields =
      Map.new(
        Regex.scan(~r/<mxCell id="([^"]+)-f" value="([^"]*)"/, xml),
        fn [_, id, value] -> {id, diagram_columns(value)} end
      )

    for [_, id, entity, frame] <-
          Regex.scan(
            ~r/<mxCell id="([^"]+)" value="([^"]*)" style="swimlane;[^"]*" vertex="1" parent="frame-([^"]+)"/,
            xml
          ),
        into: %{},
        do: {{frame, entity}, Map.get(fields, id, %{})}
  end

  defp sections(lines) do
    lines
    |> Enum.chunk_while(nil, &chunk/2, &finish/1)
    |> Enum.reject(&is_nil/1)
  end

  defp chunk(line, current) do
    case Regex.run(~r/^#### Columns of `([a-z_]+\.[a-z_]+)` \(([A-Za-z.]+)\)$/, line) do
      [_, name, entity] ->
        {:cont, finish_section(current), {name, entity, []}}

      nil ->
        cond do
          is_nil(current) -> {:cont, nil}
          String.starts_with?(line, "#") -> {:cont, finish_section(current), nil}
          true -> {:cont, append(current, line)}
        end
    end
  end

  defp finish(current), do: {:cont, finish_section(current), nil}

  defp append({name, entity, lines}, line), do: {name, entity, [line | lines]}

  defp finish_section(nil), do: nil
  defp finish_section({name, entity, lines}), do: {name, entity, Enum.reverse(lines)}

  defp table(entity, lines) do
    tables = markdown_tables(lines)

    %{
      entity: entity,
      columns: Map.new(Map.get(tables, "Column", []), &column/1),
      indexes: tables |> Map.get("Index", []) |> names(),
      rules: tables |> Map.get("Rule", []) |> names()
    }
  end

  # Groups the rows of each Markdown table by its first header, without the
  # header and its separator.
  defp markdown_tables(lines) do
    lines
    |> Enum.chunk_by(&String.starts_with?(&1, "|"))
    |> Enum.filter(fn [first | _] -> String.starts_with?(first, "|") end)
    |> Map.new(fn [header, _separator | rows] ->
      {header |> cells() |> hd(), Enum.map(rows, &cells/1)}
    end)
  end

  defp cells(row) do
    row
    |> String.trim()
    |> String.trim("|")
    |> String.split("|")
    |> Enum.map(&String.trim/1)
  end

  defp column([name, type, null, key | _]),
    do: {unquote_code(name), %{type: type, null: null == "yes", key: key}}

  defp names(rows), do: rows |> Enum.map(&(&1 |> hd() |> unquote_code())) |> Enum.sort()

  defp unquote_code(cell), do: String.trim(cell, "`")

  defp diagram_columns(value) do
    value
    |> unescape()
    |> String.replace(~r/<\/?div[^>]*>/, "")
    |> String.split("<br>", trim: true)
    |> Map.new(&diagram_column/1)
  end

  defp diagram_column(line) do
    [type, name | key] = String.split(line)
    nullable = String.ends_with?(name, "?")

    {String.trim_trailing(name, "?"), %{type: type, null: nullable, key: Enum.join(key, " ")}}
  end

  defp unescape(value) do
    value
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&amp;", "&")
  end
end
