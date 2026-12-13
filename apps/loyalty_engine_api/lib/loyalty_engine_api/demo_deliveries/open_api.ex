defmodule LoyaltyEngineApi.DemoDeliveries.OpenApi do
  @moduledoc """
  OpenAPI schemas of the demo receiver's deliveries (D40).
  """

  defmodule Delivery do
    @moduledoc "OpenAPI schema of a `demoDeliveries` resource."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.resource("demoDeliveries",
          attributes:
            OpenApiSchema.object(%{
              webhookId: %Schema{type: :string, nullable: true},
              eventType: %Schema{type: :string, nullable: true},
              verified: %Schema{
                type: :boolean,
                description:
                  "Always true: since step 11.17 the receiver keeps only deliveries whose signature verifies"
              },
              answeredWith: %Schema{type: :integer, minimum: 100, maximum: 599},
              receivedAt: %Schema{type: :string, format: :"date-time"},
              payload: %Schema{
                description: "The body received: its JSON, or its text when it is not JSON"
              }
            })
        )
        | title: "DemoDelivery",
          description: "A delivery of an event of the partner that the demo receiver took"
      },
      struct?: false
    )
  end

  defmodule DeliveryList do
    @moduledoc "OpenAPI schema of a document with the partner's deliveries."

    require OpenApiSpex

    alias LoyaltyEngineApi.DemoDeliveries.OpenApi.Delivery
    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.object(%{data: %Schema{type: :array, items: Delivery}})
        | title: "DemoDeliveryList"
      },
      struct?: false
    )
  end
end
