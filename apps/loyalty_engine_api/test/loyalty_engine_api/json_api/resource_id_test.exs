defmodule LoyaltyEngineApi.JsonApi.ResourceIdTest do
  use ExUnit.Case, async: true

  alias LoyaltyEngineApi.JsonApi.ResourceId

  @moduletag :unit

  @uuid_v4 ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  test "[BE_8_14] makes a new random UUID, version 4, each time" do
    ids = for _ <- 1..100, do: ResourceId.generate()

    assert Enum.all?(ids, &(&1 =~ @uuid_v4))
    assert ids |> Enum.uniq() |> length() == 100
  end
end
