defmodule LoyaltyEngineApi.UseCasesDocument do
  @moduledoc """
  Reads the printable use cases, `docs/use-cases/use_cases.md`, so a test
  checks them against the code.

  Every inline code outside the diagrams that names a module, such as
  `Members.UseCases.EnrolMember`, or a function, such as `Members.enrol/3`,
  is a reference; a module is written as is or without its `LoyaltyEngine` or
  `LoyaltyEngineApi` prefix. Every inline code such as `GET /api/v1/members`
  is an endpoint. Each context is a second-level heading named after its
  facade, and each use case lists its facade functions on a `**Facade:**`
  item, its use case modules on a `**Module:**` item, and the port callbacks
  it calls on a `**Ports:**` item, in groups separated by `;`, each ending
  with `in` and the adapter that implements them. Each context's table of
  ports gives a row per callback: its use case, facade function, port
  callback, and adapter.
  """

  @type citation :: {:module, String.t()} | {:function, String.t(), atom(), arity()}
  @type endpoint :: {String.t(), String.t()}
  @type port_call :: {port :: String.t(), atom(), arity(), adapter :: String.t()}
  @type use_case :: %{modules: [String.t()], ports: [port_call()]}

  @path Path.expand("../../../../docs/use-cases/use_cases.md", __DIR__)
  @prefixes ["", "LoyaltyEngine.", "LoyaltyEngineApi."]
  @reference ~r/^((?:[A-Z]\w*\.)*[A-Z]\w*)(?:\.([a-z_]\w*[?!]?)\/(\d+))?$/
  @endpoint ~r/^(GET|POST|PUT|PATCH|DELETE) (\/\S*)$/

  @spec read() :: String.t()
  def read, do: @path |> File.read!() |> without_diagrams()

  @doc "The modules and functions the document names in inline code."
  @spec references(String.t()) :: [citation()]
  def references(markdown) do
    for code <- inline_codes(markdown),
        [_ | parts] <- [Regex.run(@reference, code)],
        reference = reference(parts),
        uniq: true,
        do: reference
  end

  @doc "The HTTP endpoints the document names, as `{verb, path}`."
  @spec endpoints(String.t()) :: [endpoint()]
  def endpoints(markdown) do
    for code <- inline_codes(markdown),
        [_, verb, path] <- [Regex.run(@endpoint, code)],
        uniq: true,
        do: {verb, path}
  end

  @doc "The contexts the document describes: its second-level headings but the first."
  @spec contexts(String.t()) :: [String.t()]
  def contexts(markdown) do
    for [_, heading] <- Regex.scan(~r/^## (.+)$/m, markdown),
        heading != "How to read it",
        do: heading
  end

  @doc "The references of every `**<label>:**` item of the document, such as `Facade`."
  @spec labelled(String.t(), String.t()) :: [citation()]
  def labelled(markdown, label) do
    markdown
    |> items()
    |> Enum.filter(&String.starts_with?(&1, "**#{label}:**"))
    |> Enum.flat_map(&references/1)
  end

  @doc """
  Each use case of the document, a third-level heading, with the modules of
  its `**Module:**` item and the port calls of its `**Ports:**` item.
  """
  @spec use_cases(String.t()) :: [use_case()]
  def use_cases(markdown) do
    for section <- markdown |> String.split(~r/^### /m) |> tl() do
      modules = for {:module, module} <- labelled(section, "Module"), do: module

      ports =
        for item <- items(section),
            String.starts_with?(item, "**Ports:**"),
            group <- String.split(item, ";"),
            port_call <- port_calls(group),
            do: port_call

      %{modules: modules, ports: ports}
    end
  end

  @doc "The port calls of the ports tables: rows whose third cell is a port callback."
  @spec port_rows(String.t()) :: [port_call()]
  def port_rows(markdown) do
    for line <- String.split(markdown, "\n"),
        [_, _, _, port, adapter | _] <- [String.split(line, "|")],
        [{:function, module, function, arity}] <- [references(port)],
        [{:module, adapter_module}] <- [references(adapter)],
        do: {module, function, arity, adapter_module}
  end

  @doc "The module a reference names, with the first prefix that exists, or `nil`."
  @spec resolve(String.t()) :: module() | nil
  def resolve(name) do
    Enum.find_value(@prefixes, fn prefix ->
      module = Module.concat([prefix <> name])
      if Code.ensure_loaded?(module), do: module
    end)
  end

  # The callbacks of a group of a `**Ports:**` item, with the adapter it ends
  # with.
  defp port_calls(group) do
    {functions, adapters} = Enum.split_with(references(group), &match?({:function, _, _, _}, &1))
    [{:module, adapter}] = adapters
    for {:function, port, function, arity} <- functions, do: {port, function, arity, adapter}
  end

  defp reference([module]),
    do: if(String.contains?(module, "."), do: {:module, module})

  defp reference([module, function, arity]),
    do: {:function, module, String.to_atom(function), String.to_integer(arity)}

  defp without_diagrams(markdown), do: Regex.replace(~r/^```.*?^```$/ms, markdown, "")

  defp inline_codes(markdown) do
    for [_, code] <- Regex.scan(~r/`([^`]+)`/, markdown),
        do: code |> String.split() |> Enum.join(" ")
  end

  # The list items, each with its wrapped lines joined.
  defp items(markdown) do
    markdown
    |> String.split(~r/\n(?=- )|\n\n/)
    |> Enum.map(&(&1 |> String.trim_leading("- ") |> String.split() |> Enum.join(" ")))
  end
end
