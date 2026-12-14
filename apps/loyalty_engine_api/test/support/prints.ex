defmodule LoyaltyEngineApi.Prints do
  @moduledoc """
  Reads the fingerprints of the printed documents, so a test checks that
  each print was made from its current sources.

  Every folder of the repository's `docs/` with prints keeps a
  `prints.json`, which its script writes after printing, through
  `bin/lib/prints.py`: the glob of the documents that each need a print,
  the script, and for each print the repository paths of its sources, the
  pinned tools that change it, and their fingerprint, the SHA-256 of the
  lines `file <path> <SHA-256 of its content>`, one per source in order,
  then `tool <tool>`, one per tool in order, each ending in a newline.
  """

  @type print :: %{
          path: String.t(),
          sources: [String.t()],
          tools: [String.t()],
          sha256: String.t()
        }
  @type manifest :: %{
          path: String.t(),
          script: String.t(),
          documents: String.t(),
          prints: [print()]
        }

  @root Path.expand("../../../..", __DIR__)

  @doc "The repository's root, which the manifests' paths are relative to."
  @spec root() :: String.t()
  def root, do: @root

  @doc "Every manifest under `docs/`, read."
  @spec manifests() :: [manifest()]
  def manifests do
    for path <- Path.wildcard(Path.join(@root, "docs/**/prints.json")) do
      manifest = path |> File.read!() |> Jason.decode!()

      prints =
        for {print, entry} <- manifest["prints"] do
          %{
            path: print,
            sources: entry["sources"],
            tools: entry["tools"],
            sha256: entry["sha256"]
          }
        end

      %{
        path: Path.relative_to(path, @root),
        script: manifest["script"],
        documents: manifest["documents"],
        prints: prints
      }
    end
  end

  @doc "The fingerprint of the sources and tools, as `bin/lib/prints.py` computes it."
  @spec fingerprint([String.t()], [String.t()]) :: String.t()
  def fingerprint(sources, tools) do
    lines =
      Enum.map(sources, &"file #{&1} #{sha256(File.read!(Path.join(@root, &1)))}\n") ++
        Enum.map(tools, &"tool #{&1}\n")

    sha256(lines)
  end

  @doc "Whether the repository has the path."
  @spec exists?(String.t()) :: boolean()
  def exists?(path), do: File.exists?(Path.join(@root, path))

  @doc "The repository paths a manifest's glob of documents matches."
  @spec documents(manifest()) :: [String.t()]
  def documents(%{documents: glob}),
    do: for(path <- Path.wildcard(Path.join(@root, glob)), do: Path.relative_to(path, @root))

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
end
