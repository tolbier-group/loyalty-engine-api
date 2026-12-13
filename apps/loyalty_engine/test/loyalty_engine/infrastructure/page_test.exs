defmodule LoyaltyEngine.Infrastructure.PageTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Infrastructure.Page

  test "[BE_5_3] defaults to the first page of 20 items" do
    assert Page.new(%{}) == {:ok, %Page{number: 1, size: 20}}
  end

  test "[BE_5_3] accepts a page number and a size of up to 100 items" do
    assert Page.new(%{number: 3, size: 100}) == {:ok, %Page{number: 3, size: 100}}
  end

  for attrs <- [
        %{number: 0},
        %{number: -1},
        %{number: "2"},
        %{size: 0},
        %{size: 101},
        %{size: 1.5}
      ] do
    test "[BE_5_3] rejects #{inspect(attrs)}" do
      assert Page.new(unquote(Macro.escape(attrs))) == {:error, :invalid_page}
    end
  end

  test "[BE_5_3] rejects input that is not a map" do
    assert Page.new(nil) == {:error, :invalid_page}
  end

  test "[BE_5_3] computes the offset of a page" do
    assert Page.offset(%Page{number: 3, size: 20}) == 40
  end

  test "[BE_5_7] accepts the last page whose offset fits in a bigint" do
    number = div(9_223_372_036_854_775_807, 20) + 1

    assert {:ok, %Page{number: ^number}} = Page.new(%{number: number})
  end

  test "[BE_5_7] rejects a page whose offset does not fit in a bigint" do
    assert Page.new(%{number: div(9_223_372_036_854_775_807, 20) + 2}) ==
             {:error, :invalid_page}
  end
end
