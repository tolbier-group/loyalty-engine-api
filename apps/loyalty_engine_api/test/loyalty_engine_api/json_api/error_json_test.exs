defmodule LoyaltyEngineApi.JsonApi.ErrorJSONTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngineApi.JsonApi.ErrorJSON

  test "[BE_5_4] renders 404 as a JSON:API error document without a database connection" do
    assert ErrorJSON.render("404.json", %{}) == %{
             errors: [%{status: "404", code: "not_found", title: "Not Found"}]
           }
  end

  test "[BE_5_4] renders 500 as a JSON:API error document without a database connection" do
    assert ErrorJSON.render("500.json", %{}) == %{
             errors: [
               %{status: "500", code: "internal_server_error", title: "Internal Server Error"}
             ]
           }
  end
end
