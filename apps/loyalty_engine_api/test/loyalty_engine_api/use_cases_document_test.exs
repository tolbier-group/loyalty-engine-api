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

  test "[BE_11_26] gives every function of each facade to a use case", %{document: document} do
    documented =
      for {:function, module, function, arity} <- UseCasesDocument.labelled(document, "Facade"),
          do: {UseCasesDocument.resolve(module), function, arity}

    undocumented =
      for context <- UseCasesDocument.contexts(document),
          facade = Module.concat(LoyaltyEngine, context),
          {function, arity} <- widest(facade.__info__(:functions)),
          {facade, function, arity} not in documented,
          do: {facade, function, arity}

    assert UseCasesDocument.contexts(document) != []
    assert undocumented == []
  end

  test "[BE_11_26] makes every use case module of each context exactly one use case",
       %{document: document} do
    documented =
      for {:module, module} <- UseCasesDocument.labelled(document, "Module"),
          do: UseCasesDocument.resolve(module)

    {:ok, modules} = :application.get_key(:loyalty_engine, :modules)

    undocumented =
      for context <- UseCasesDocument.contexts(document),
          prefix = "Elixir.LoyaltyEngine.#{context}.UseCases.",
          module <- modules,
          String.starts_with?(Atom.to_string(module), prefix),
          module not in documented,
          do: module

    assert undocumented == []
    assert documented -- Enum.uniq(documented) == []
  end

  defp exists?({:module, name}), do: UseCasesDocument.resolve(name) != nil

  defp exists?({:function, name, function, arity}) do
    module = UseCasesDocument.resolve(name)
    module != nil and function_exported?(module, function, arity)
  end

  # A function with default arguments is documented by its widest arity.
  defp widest(functions) do
    functions
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {function, arities} -> {function, Enum.max(arities)} end)
  end
end
