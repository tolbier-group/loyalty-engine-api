defmodule LoyaltyEngineApi.PrintsTest do
  # The prints under docs/, PDFs that scripts make from documents the tests
  # keep in step with the code, follow their documents: a source that
  # changes after its print fails here until its script prints it again.
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngineApi.Prints

  setup_all do
    %{manifests: Prints.manifests()}
  end

  test "[BE_11_38] makes every print from its current sources", %{manifests: manifests} do
    stale =
      for manifest <- manifests,
          print <- manifest.prints,
          Enum.all?(print.sources, &Prints.exists?/1),
          Prints.fingerprint(print.sources, print.tools) != print.sha256,
          do: {manifest.script, print.path}

    assert manifests != []

    assert stale == [],
           "a source changed after its print; run #{scripts(stale)}: #{inspect(stale)}"
  end

  test "[BE_11_38] gives every document a print, and every print its sources",
       %{manifests: manifests} do
    missing =
      for manifest <- manifests,
          path <- unprinted(manifest) ++ absent(manifest),
          do: {manifest.script, path}

    assert missing == [],
           "a document or print is missing; run #{scripts(missing)}: #{inspect(missing)}"
  end

  # The documents of the manifest's glob that no print is made from.
  defp unprinted(manifest),
    do: Prints.documents(manifest) -- Enum.flat_map(manifest.prints, & &1.sources)

  # The prints and sources the manifest names that the repository lacks.
  defp absent(manifest) do
    paths = Enum.flat_map(manifest.prints, &[&1.path | &1.sources])
    for path <- Enum.uniq(paths), not Prints.exists?(path), do: path
  end

  defp scripts(failures), do: failures |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.join(", ")
end
