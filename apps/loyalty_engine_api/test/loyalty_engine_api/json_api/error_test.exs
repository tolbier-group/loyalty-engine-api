defmodule LoyaltyEngineApi.JsonApi.ErrorTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngineApi.JsonApi.Error

  test "[BE_6_20] builds a 422 invalid attribute error that points to the attribute" do
    assert Error.invalid_attribute("externalReference", :too_long, "too long") == %{
             status: "422",
             code: "too_long",
             title: "Invalid attribute",
             detail: "too long",
             source: %{pointer: "/data/attributes/externalReference"}
           }
  end
end
