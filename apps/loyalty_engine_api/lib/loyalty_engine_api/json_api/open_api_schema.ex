defmodule LoyaltyEngineApi.JsonApi.OpenApiSchema do
  @moduledoc """
  Builds the OpenAPI schemas and responses of JSON:API documents (D40), so the
  schema modules of each capability only describe their own attributes and
  relationships. Objects reject undocumented members, so the HTTP tests catch
  a response that drifts from its schema.
  """

  alias LoyaltyEngineApi.JsonApi.OpenApi.ErrorDocument
  alias OpenApiSpex.Schema
  alias Plug.Conn.Status

  @media_type "application/vnd.api+json"

  @typedoc "An OpenAPI schema, inline or as a schema module."
  @type schema :: Schema.t() | module()

  @typedoc "A response of an operation, as `OpenApiSpex.ControllerSpecs` takes it."
  @type response :: {String.t(), String.t(), schema()}

  @doc "The JSON:API media type of every request and response document."
  @spec media_type() :: String.t()
  def media_type, do: @media_type

  @doc "A closed object schema: every property is required unless listed as optional."
  @spec object(%{atom() => schema()}, [atom()]) :: Schema.t()
  def object(properties, optional \\ []) do
    %Schema{
      type: :object,
      properties: properties,
      required: Enum.sort(Map.keys(properties) -- optional),
      additionalProperties: false
    }
  end

  @doc """
  A resource object of a type, with its `id`, its attributes and
  relationships when it has them, and `links.self` when it has an endpoint.
  """
  @spec resource(String.t(), keyword()) :: Schema.t()
  def resource(type, opts) do
    [type: type_schema(type), id: %Schema{type: :string, format: :uuid}]
    |> put_member(:attributes, opts[:attributes])
    |> put_member(:relationships, opts[:relationships] && object(opts[:relationships]))
    |> put_member(:links, opts[:self_link?] && object(%{self: %Schema{type: :string}}))
    |> Map.new()
    |> object()
  end

  @doc """
  A to-one relationship to a resource type, or to one of several types, empty
  when `nullable?`.
  """
  @spec to_one(String.t() | [String.t()], boolean()) :: Schema.t()
  def to_one(type_or_types, nullable? \\ false) do
    object(%{data: %Schema{identifier(type_or_types) | nullable: nullable?}})
  end

  @doc "A to-many relationship to a resource type, with an optional `related` link."
  @spec to_many(String.t(), boolean()) :: Schema.t()
  def to_many(type, related_link? \\ false) do
    %{data: %Schema{type: :array, items: identifier(type)}}
    |> then(&if related_link?, do: Map.put(&1, :links, object(%{related: string()})), else: &1)
    |> object()
  end

  @doc "A document with one resource and the resources it includes."
  @spec document(schema(), schema()) :: Schema.t()
  def document(resource, included) do
    object(%{data: resource, included: %Schema{type: :array, items: included}})
  end

  @doc "A document with a page of resources, the resources they include, and pagination."
  @spec collection(schema(), schema()) :: Schema.t()
  def collection(resource, included) do
    resource
    |> page_properties()
    |> Map.put(:included, %Schema{type: :array, items: included})
    |> object()
  end

  @doc "A document with a page of resources that include none, and pagination."
  @spec collection(schema()) :: Schema.t()
  def collection(resource), do: resource |> page_properties() |> object()

  defp page_properties(resource) do
    %{
      data: %Schema{type: :array, items: resource},
      links:
        object(%{
          first: string(),
          prev: %Schema{string() | nullable: true},
          next: %Schema{string() | nullable: true},
          last: string()
        }),
      meta: object(%{total: %Schema{type: :integer, minimum: 0}})
    }
  end

  @doc "A request document with a resource of a type and its attributes."
  @spec request(String.t(), Schema.t()) :: Schema.t()
  def request(type, attributes) do
    %Schema{
      type: :object,
      required: [:data],
      properties: %{
        data: %Schema{
          type: :object,
          required: [:type, :attributes],
          properties: %{type: type_schema(type), attributes: attributes}
        }
      }
    }
  end

  @doc "A response with a JSON:API document."
  @spec response(String.t(), schema()) :: response()
  def response(description, schema), do: {description, @media_type, schema}

  @doc "The error responses of an operation, one per status."
  @spec errors([pos_integer()]) :: [{pos_integer(), response()}]
  def errors(statuses) do
    for status <- statuses,
        do: {status, response(Status.reason_phrase(status), ErrorDocument)}
  end

  @doc "A path parameter with a public id."
  @spec id_parameter(atom(), String.t()) :: {atom(), keyword()}
  def id_parameter(name, description),
    do: {name, [in: :path, required: true, description: description, type: :string]}

  @doc "The query parameters of a page."
  @spec page_parameters() :: [{atom(), keyword()}]
  def page_parameters do
    [
      "page[number]": [in: :query, description: "Page number, from 1", type: :integer],
      "page[size]": [
        in: :query,
        description:
          "Page size, from 1 to the largest that `GET /api/v1/settings` gives, 100 by default",
        type: :integer
      ]
    ]
  end

  @doc "The `Idempotency-Key` header of the actions that move points (D28)."
  @spec idempotency_key_parameter() :: {atom(), keyword()}
  def idempotency_key_parameter do
    {:"Idempotency-Key",
     [
       in: :header,
       required: true,
       description: "Identifies the action, so a retry returns the same transaction",
       type: :string
     ]}
  end

  @doc """
  The optional `X-CSRF-Token` header of an action that changes state, needed
  with the session cookie but not with a bearer token (D42).
  """
  @spec csrf_token_parameter() :: {atom(), keyword()}
  def csrf_token_parameter do
    {:"X-CSRF-Token",
     [
       in: :header,
       required: false,
       description: "The CSRF token of the session, required with the session cookie",
       type: :string
     ]}
  end

  @doc """
  The `X-Partner-Id` header of the partner routes, by which an operator
  chooses the partner they act for (D52).
  """
  @spec partner_parameter() :: {atom(), keyword()}
  def partner_parameter do
    {:"X-Partner-Id",
     [
       in: :header,
       required: false,
       description:
         "The public id of the partner to act for: required of operators, who get 400 " <>
           "partner_required without it. Anyone else gets 403 partner_choice_not_allowed, " <>
           "and an unknown partner 404. A user who is neither an operator nor a partner's " <>
           "user, such as a member, acts for no partner and gets 403 partner_user_required.",
       type: :string
     ]}
  end

  @doc "The credentials an authenticated operation accepts: the session cookie or a bearer token."
  @spec security() :: [%{String.t() => []}]
  def security, do: [%{"sessionCookie" => []}, %{"bearerToken" => []}]

  defp put_member(members, _name, nil), do: members
  defp put_member(members, _name, false), do: members
  defp put_member(members, name, schema), do: [{name, schema} | members]

  defp identifier(type), do: object(%{type: type_schema(type), id: string()})

  defp type_schema(types) when is_list(types), do: %Schema{type: :string, enum: types}
  defp type_schema(type), do: %Schema{type: :string, enum: [type]}

  defp string, do: %Schema{type: :string}
end
