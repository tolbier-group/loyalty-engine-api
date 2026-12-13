defmodule LoyaltyEngineApi.ConventionsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  test "[BE_3_1] every API test file declares exactly one test type" do
    assert LoyaltyEngine.TestTypes.files_without_one_type(Path.expand(".", __DIR__)) == []
  end

  test "[BE_7_3] every documented route is requested by a file of requests/" do
    requests =
      Path.expand("../requests", __DIR__)
      |> Path.join("**/*.http")
      |> Path.wildcard()
      |> Enum.map_join("\n", &File.read!/1)

    unrequested =
      for %{verb: verb, path: path} = route <- LoyaltyEngineApi.Router.__routes__(),
          LoyaltyEngineApi.ApiSpec.documented_route?(route),
          not Regex.match?(request_line(verb, path), requests),
          do: "#{verb |> Atom.to_string() |> String.upcase()} #{path}"

    assert unrequested == []
  end

  # A request line for the route, with any value in place of its path params.
  defp request_line(verb, path) do
    pattern =
      path
      |> String.split("/")
      |> Enum.map_join("/", fn
        ":" <> _param -> "[^/?\\s]+"
        segment -> Regex.escape(segment)
      end)

    Regex.compile!(
      "^#{verb |> Atom.to_string() |> String.upcase()} \\{\\{baseUrl\\}\\}#{pattern}(\\?|\\s|$)",
      "m"
    )
  end
end
