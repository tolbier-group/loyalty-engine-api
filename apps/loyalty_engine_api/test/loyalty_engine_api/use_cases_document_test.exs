defmodule LoyaltyEngineApi.UseCasesDocumentTest do
  # The printable use cases, docs/use-cases/, follow the code: a module,
  # function, or endpoint that is renamed or removed, or a facade function or
  # use case module that is added, fails here until the document follows.
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngineApi.UseCasesDocument

  setup_all do
    %{document: UseCasesDocument.read()}
  end

  test "[BE_11_26] names only modules and functions that exist", %{document: document} do
    missing =
      for reference <- UseCasesDocument.references(document),
          not exists?(reference),
          do: reference

    assert missing == []
  end

  test "[BE_11_26] names only endpoints of the router", %{document: document} do
    routes =
      for route <- Phoenix.Router.routes(LoyaltyEngineApi.Router),
          do: {route.verb |> to_string() |> String.upcase(), route.path}

    assert UseCasesDocument.endpoints(document) -- routes == []
  end

  test "[BE_11_31] gives every function of each facade to a use case, or names it as none",
       %{document: document} do
    documented =
      for label <- ["Facade", "Not a use case"],
          {:function, module, function, arity} <- UseCasesDocument.labelled(document, label),
          do: {UseCasesDocument.resolve(module), function, arity}

    undocumented =
      for context <- UseCasesDocument.contexts(),
          facade = Module.concat(LoyaltyEngine, context),
          {function, arity} <- widest(facade.__info__(:functions)),
          {facade, function, arity} not in documented,
          do: {facade, function, arity}

    assert documented != []
    assert undocumented == []
  end

  test "[BE_11_33] makes every use case module of each context exactly one use case, or a helper",
       %{document: document} do
    documented =
      for {:module, module} <- UseCasesDocument.labelled(document, "Module"),
          do: UseCasesDocument.resolve(module)

    helpers = helpers(document)
    {:ok, modules} = :application.get_key(:loyalty_engine, :modules)

    undocumented =
      for context <- UseCasesDocument.contexts(),
          prefix = "Elixir.LoyaltyEngine.#{context}.UseCases.",
          module <- modules,
          String.starts_with?(Atom.to_string(module), prefix),
          module not in documented and module not in helpers,
          do: module

    assert undocumented == []
    assert documented -- Enum.uniq(documented) == []
    assert Enum.filter(documented, &(&1 in helpers)) == []
  end

  test "[BE_11_33] names the ports each use case module or its helpers call, and the adapter functions",
       %{document: document} do
    helpers = helpers(document)

    wrong =
      for %{modules: [module], ports: ports} <- UseCasesDocument.use_cases(document),
          use_case = UseCasesDocument.resolve(module),
          {port_name, function, arity, adapter_name} = call <- ports,
          port = UseCasesDocument.resolve(port_name),
          adapter = UseCasesDocument.resolve(adapter_name),
          port == nil or {function, arity} not in callbacks(port) or
            not calls?(use_case, helpers, function) or
            not implements?(adapter, port, function, arity),
          do: {module, call}

    assert wrong == []
  end

  test "[BE_11_35] gives every callback of each port to a use case, or names it as none, and its table the functions",
       %{document: document} do
    documented =
      for %{ports: ports} <- UseCasesDocument.use_cases(document), call <- ports, do: call

    called =
      for {port, function, arity, _adapter} <- documented,
          uniq: true,
          do: {UseCasesDocument.resolve(port), function, arity}

    # A callback that only a process outside the use cases calls, such as the
    # imports pipeline's producer, is on a `**Not a use case:**` item.
    named =
      for {:function, port, function, arity} <-
            UseCasesDocument.labelled(document, "Not a use case"),
          do: {UseCasesDocument.resolve(port), function, arity}

    callbacks = called ++ named

    {:ok, modules} = :application.get_key(:loyalty_engine, :modules)

    uncalled =
      for context <- UseCasesDocument.contexts(),
          prefix = "Elixir.LoyaltyEngine.#{context}.Ports.",
          port <- modules,
          String.starts_with?(Atom.to_string(port), prefix),
          {function, arity} <- port.behaviour_info(:callbacks),
          {port, function, arity} not in callbacks,
          do: {port, function, arity}

    assert documented != []
    assert uncalled == []

    rows =
      for {module, call} <- UseCasesDocument.port_rows(document),
          do: {UseCasesDocument.resolve(module), call}

    listed =
      for %{modules: [module], ports: ports} <- UseCasesDocument.use_cases(document),
          call <- ports,
          do: {UseCasesDocument.resolve(module), call}

    assert Enum.sort(rows) == Enum.sort(listed)
  end

  defp exists?({:module, name}), do: UseCasesDocument.resolve(name) != nil

  defp exists?({:function, name, function, arity}) do
    module = UseCasesDocument.resolve(name)

    module != nil and
      (function_exported?(module, function, arity) or {function, arity} in callbacks(module))
  end

  defp callbacks(module) do
    if function_exported?(module, :behaviour_info, 1),
      do: module.behaviour_info(:callbacks),
      else: []
  end

  # The modules of the contexts' use cases that are helpers of them, on a
  # `**Not a use case:**` item, such as `Movements.NotifiedMovement`.
  defp helpers(document) do
    for {:module, module} <- UseCasesDocument.labelled(document, "Not a use case"),
        helper = UseCasesDocument.resolve(module),
        helper != nil,
        do: helper
  end

  # The use case calls the callback through the port's configured adapter, as
  # `member_store().function(`; its source, or that of a helper it names,
  # names it so.
  defp calls?(use_case, helpers, function) do
    source = source(use_case)

    used =
      for helper <- helpers,
          String.contains?(source, inspect(helper) |> String.split(".") |> List.last()),
          do: source(helper)

    Enum.any?([source | used], &String.contains?(&1, ").#{function}("))
  end

  defp source(module), do: module.module_info(:compile)[:source] |> to_string() |> File.read!()

  defp implements?(adapter, port, function, arity) do
    behaviours =
      adapter.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    port in behaviours and function_exported?(adapter, function, arity)
  end

  # A function with default arguments is documented by its widest arity.
  defp widest(functions) do
    functions
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {function, arities} -> {function, Enum.max(arities)} end)
  end
end
