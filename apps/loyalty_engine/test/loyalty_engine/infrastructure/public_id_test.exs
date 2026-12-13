defmodule LoyaltyEngine.Infrastructure.PublicIdTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Infrastructure.PublicId

  test "[BE_5_8] casts a UUID to its lowercase form" do
    uuid = Ecto.UUID.generate()

    assert PublicId.cast(String.upcase(uuid)) == {:ok, uuid}
  end

  for public_id <- ["42", "", nil, 42] do
    test "[BE_5_8] does not find the public id #{inspect(public_id)}" do
      assert PublicId.cast(unquote(public_id)) == {:error, :not_found}
    end
  end
end
