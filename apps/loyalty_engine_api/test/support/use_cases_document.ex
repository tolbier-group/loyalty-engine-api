defmodule LoyaltyEngineApi.UseCasesDocument do
  @moduledoc """
  Reads the printable use cases, one document per context,
  `docs/use-cases/<context>_use_cases.md`, so a test checks them against the
  code. The file's name gives the context, such as `Members` for
  `members_use_cases.md`.

  Every inline code outside the diagrams that names a module, such as
  `Members.UseCases.EnrolMember`, or a function, such as `Members.enrol/4`,
  is a reference; a module is written as is, without its `LoyaltyEngine` or
  `LoyaltyEngineApi` prefix, or, for a use case module, a port, or an
  adapter, without the `LoyaltyEngine.<Context>.UseCases`, `.Ports`, or
  `.Adapters` prefix of its context; a name two contexts share, such as a
  port, is written with its context, as `Ledger.Ports.MemberLookup`. Every
  inline code such as `GET /api/v1/members` is an endpoint. Each use case is
  a second-level heading with its key, such as `## MEM-1. Enrol a customer`,
  and lists its facade functions on a `**Facade:**` item, its use case
  modules on a `**Module:**` item, and the ports it calls on a `**Ports:**`
  item, in groups separated by `;`: a port, `in`, and the adapter functions
  that implement the callbacks it calls, such as `MemberEnroller`, in
  `Ecto.MemberStore.link_member/1`, or none, as `**Ports:** none`. A facade
  function that serves no use case, a module of the use cases that only
  helps them, and a port's callback that only a process outside the use
  cases calls, such as the imports pipeline's producer, is on a
  `**Not a use case:**` item. Each context's table of
  ports gives a row per adapter function: its use case, the use case
  module's function, the port, and the adapter function; a blank function
  cell repeats the one above.

  A use case cites an error code in two ways: as the atom of an inline
  `{:error, :code}` or `{:error, {:code, ...}}` anywhere in its section, and
  as an inline code with an underscore, such as `customer_reference_taken`,
  on an item of its `**Alternative flows and errors:**`. It cites an audit
  action as an inline code with an underscore that follows `record`,
  `records`, or `recorded` within three words, such as "records the actor's
  `member_enrolled`", with the codes listed after it, joined by commas, `or`,
  or `and`.
  """

  @type citation :: {:module, String.t()} | {:function, String.t(), atom(), arity()}
  @type endpoint :: {String.t(), String.t()}
  @type port_call :: {port :: String.t(), atom(), arity(), adapter :: String.t()}
  @type use_case :: %{
          key: String.t(),
          modules: [String.t()],
          facades: [String.t()],
          ports: [port_call()],
          errors: [String.t()],
          actions: [String.t()]
        }
  @type port_row :: {use_case_module :: String.t(), port_call()}

  @dir Path.expand("../../../../docs/use-cases", __DIR__)
  @paths Path.wildcard(Path.join(@dir, "*_use_cases.md"))
  for path <- @paths, do: @external_resource(path)
  @contexts for(path <- @paths, do: path |> Path.basename("_use_cases.md") |> Macro.camelize())
  @prefixes ["", "LoyaltyEngine.", "LoyaltyEngineApi."] ++
              for(
                context <- @contexts,
                kind <- ["UseCases", "Ports", "Adapters"],
                do: "LoyaltyEngine.#{context}.#{kind}."
              )
  @reference ~r/^((?:[A-Z]\w*\.)*[A-Z]\w*)(?:\.([a-z_]\w*[?!]?)\/(\d+))?$/
  @endpoint ~r/^(GET|POST|PUT|PATCH|DELETE) (\/\S*)$/
  @code ~r/`([a-z][a-z0-9]*(?:_[a-z0-9]+)+)`/

  @doc "Recompiles when a context's document is added or removed."
  @spec __mix_recompile__?() :: boolean()
  def __mix_recompile__?, do: Path.wildcard(Path.join(@dir, "*_use_cases.md")) != @paths

  @doc "Every context's document, joined, without its diagrams."
  @spec read() :: String.t()
  def read, do: Enum.map_join(@paths, "\n\n", &(&1 |> File.read!() |> without_diagrams()))

  @doc "Each context with its document, without its diagrams, in the order of `contexts/0`."
  @spec documents() :: [{String.t(), String.t()}]
  def documents,
    do: Enum.zip(@contexts, Enum.map(@paths, &(&1 |> File.read!() |> without_diagrams())))

  @doc "The contexts with a document, after the names of their files."
  @spec contexts() :: [String.t()]
  def contexts, do: @contexts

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

  @doc "The references of every `**<label>:**` item of the document, such as `Facade`."
  @spec labelled(String.t(), String.t()) :: [citation()]
  def labelled(markdown, label) do
    markdown
    |> items()
    |> Enum.filter(&String.starts_with?(&1, "**#{label}:**"))
    |> Enum.flat_map(&references/1)
  end

  @doc """
  Each use case of the document, a second-level heading with its key, with
  the modules of its `**Module:**` item, the modules of the functions of its
  `**Facade:**` item, the port calls of its `**Ports:**` item, and the error
  codes and audit actions it cites.
  """
  @spec use_cases(String.t()) :: [use_case()]
  def use_cases(markdown) do
    for section <- markdown |> String.split(~r/^## (?=[A-Z]+-\d+\. )/m) |> tl() do
      [key | _] = String.split(section, ".", parts: 2)
      modules = for {:module, module} <- labelled(section, "Module"), do: module

      facades =
        for {:function, facade, _, _} <- labelled(section, "Facade"), uniq: true, do: facade

      ports =
        for item <- items(section),
            String.starts_with?(item, "**Ports:**"),
            group <- String.split(item, ";"),
            port_call <- port_calls(group),
            do: port_call

      %{
        key: key,
        modules: modules,
        facades: facades,
        ports: ports,
        errors: errors(section),
        actions: actions(section)
      }
    end
  end

  @doc """
  The rows of the ports tables, each with the module of its use case
  function: rows of a port and an adapter function.
  """
  @spec port_rows(String.t()) :: [port_row()]
  def port_rows(markdown) do
    rows =
      for line <- String.split(markdown, "\n"),
          [_, _, function_cell, port_cell, adapter_cell, _] <- [String.split(line, "|")],
          [port] <- [inline_codes(port_cell)],
          Regex.match?(~r/^[A-Z][\w.]*$/, port),
          [{:function, adapter, function, arity}] <- [references(adapter_cell)],
          do: {references(function_cell), {port, function, arity, adapter}}

    {rows, _module} =
      Enum.map_reduce(rows, nil, fn
        {[{:function, module, _, _}], call}, _previous -> {{module, call}, module}
        {[], call}, previous -> {{previous, call}, previous}
      end)

    rows
  end

  @doc "The module a reference names, with the first prefix that exists, or `nil`."
  @spec resolve(String.t()) :: module() | nil
  def resolve(name) do
    Enum.find_value(@prefixes, fn prefix ->
      module = Module.concat([prefix <> name])
      if Code.ensure_loaded?(module), do: module
    end)
  end

  # The calls of a group of a `**Ports:**` item: its port, the first inline
  # code, and the adapter functions after it; none in an item without code,
  # such as `**Ports:** none`.
  defp port_calls(group) do
    case inline_codes(group) do
      [port | _] ->
        for {:function, adapter, function, arity} <- references(group),
            do: {port, function, arity, adapter}

      [] ->
        []
    end
  end

  # The error codes a use case cites: the atoms of its `{:error, ...}` codes
  # and the codes with an underscore on its alternative flows and errors.
  defp errors(section) do
    tuples = for [_, code] <- Regex.scan(~r/`\{:error, \{?:([a-z]\w*)/, section), do: code

    flows =
      case Regex.run(
             ~r/\*\*Alternative flows and errors:\*\*(.*?)(?=\n\*\*[^*\n]+:\*\*|\z)/s,
             section
           ) do
        [_, flows] -> for [_, code] <- Regex.scan(@code, flows), do: code
        nil -> []
      end

    Enum.uniq(tuples ++ flows)
  end

  # The audit actions a use case cites: the codes with an underscore after
  # `record`, `records`, or `recorded`, within three words.
  defp actions(section) do
    text = section |> String.split() |> Enum.join(" ")

    for [_, list] <-
          Regex.scan(
            ~r/\brecord(?:s|ed)? (?:[\w'’]+ ){0,3}((?:`[a-z_]+`(?:,? (?:or |and )?)?)+)/,
            text
          ),
        [_, code] <- Regex.scan(@code, list),
        uniq: true,
        do: code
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
