defmodule LoyaltyEngineApi.ArchitectureGraphTest do
  # The architecture poster, docs/architecture/, follows the code: its graph,
  # poster.dot, is generated from the router, the supervision trees, the use
  # cases documents, and the adapters' sources, so any change to them fails
  # here until bin/architecture-poster draws it again; PrintsTest then ties
  # the poster's PDF and SVG to poster.dot.
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngineApi.ArchitectureGraph
  alias LoyaltyEngineApi.UseCasesDocument

  @path Path.expand("../../../../docs/architecture/poster.dot", __DIR__)

  setup_all do
    %{dot: ArchitectureGraph.dot()}
  end

  test "[BE_11_39] keeps the poster's graph in step with the code", %{dot: dot} do
    if File.read!(@path) != dot,
      do: flunk("docs/architecture/poster.dot is behind the code; run bin/architecture-poster")
  end

  test "[BE_11_39] draws every route, facade, and use case", %{dot: dot} do
    routes =
      for route <- Phoenix.Router.routes(LoyaltyEngineApi.Router),
          do: "#{String.upcase(to_string(route.verb))} #{route.path}"

    facades = for context <- UseCasesDocument.contexts(), do: ~s("LoyaltyEngine.#{context}")

    use_cases =
      for {_context, markdown} <- UseCasesDocument.documents(),
          [_, key] <- Regex.scan(~r/^## ([A-Z]+-\d+)\. /m, markdown),
          do: "<b>#{key} "

    missing = Enum.reject(routes ++ facades ++ use_cases, &String.contains?(dot, &1))

    assert routes != [] and use_cases != []
    assert missing == []
  end
end
