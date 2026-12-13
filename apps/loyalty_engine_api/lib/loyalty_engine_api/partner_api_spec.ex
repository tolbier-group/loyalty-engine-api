defmodule LoyaltyEngineApi.PartnerApiSpec do
  @moduledoc """
  The partner's OpenAPI document (D63), apart from the internal one of
  `LoyaltyEngineApi.ApiSpec`: only the operations a partner's API key
  reaches, authenticated by that key alone, the webhooks the partner
  receives, and a guide to them. It is public, at `/api/openapi` and its
  reference page `/api/docs`, and exported to `openapi.partner.json`.

  It is OpenAPI 3.1, the first version with `webhooks`, which the library,
  of 3.0, adds as an extension of the document.
  """

  @behaviour OpenApiSpex.OpenApi

  alias LoyaltyEngine.Webhooks
  alias LoyaltyEngineApi.ApiSpec
  alias OpenApiSpex.Components
  alias OpenApiSpex.OpenApi
  alias OpenApiSpex.Operation
  alias OpenApiSpex.PathItem
  alias OpenApiSpex.SecurityScheme

  @verbs [:get, :put, :post, :delete, :patch]

  # Headers of the internal document that a partner's systems never send: the
  # operators' choice of partner and the session cookie's CSRF token.
  @internal_headers ["X-Partner-Id", "X-CSRF-Token"]

  @guide_start """
  The API of a partner's systems: enrol members, earn, redeem, and reverse
  points in their wallets, and read their transactions, as a JSON:API
  (`application/vnd.api+json`). Every request sends the partner's API key,
  created in the partner panel, as `Authorization: Bearer <key>`. Actions
  that move points require an `Idempotency-Key` header, and a retry with the
  same key and request returns the same transaction.

  An error answers with a JSON:API `errors` array. Decide on each error's
  `status`, `code`, and `source.pointer`, which are stable; its `title` and
  `detail` are text for developers and may change.

  `GET /api/v1/settings` gives the API's limits in force, such as the import
  file's size, the largest page, and how webhooks are delivered; read them
  there rather than hard-coding them.

  ## Webhooks

  Every earn, redemption, and reversal of the partner's members is sent to
  the partner's webhook endpoint as an event, `transaction.earned`,
  `transaction.redeemed`, or `transaction.reversed`: a `POST` with a JSON
  body, described under *Webhooks*, signed as
  [Standard Webhooks](https://www.standardwebhooks.com/) defines. The
  operations of an import send none: when it ends, with every row applied or
  failed, one `import.completed` event has its totals, and
  `GET /api/v1/imports/{import_id}/rows` what each row did.

  ### Verifying a delivery

  Each delivery carries `webhook-id`, the event's id; `webhook-timestamp`,
  when it was sent, in Unix seconds; and `webhook-signature`, `v1,` and the
  Base64 HMAC-SHA256 of `<webhook-id>.<webhook-timestamp>.<body>` with the
  secret's bytes, the Base64 after its `whsec_` prefix. Verify it on the raw
  body, before parsing it, with a Standard Webhooks library, which most
  languages have:

  ```js
  import { Webhook } from "standardwebhooks";

  const payload = new Webhook(secret).verify(rawBody, headers);
  ```

  """

  # The guide's fixed parts, before and after the delivery policy, which
  # guide/0 writes from the policy in force (D71).
  @guide_end """
  `GET /api/v1/webhook-events` lists the events with their status,
  `GET /api/v1/webhook-events/{id}` shows each attempt with its answer or
  error, and `POST /api/v1/webhook-events/{id}/redelivery` sends a failed
  event again, under the same id.

  ### Duplicates and order

  Delivery is at least once: an event may arrive twice, with the same
  `webhook-id`, so drop an id already processed. Events may arrive out of
  order; each one's `timestamp` tells when it happened.

  ### The endpoint and its secret

  A partner sets its endpoint, an `https` URL, in the partner panel, which
  shows its `whsec_` secret once. Its host must reach only public addresses:
  a private or reserved address, or a name that resolves to one, is refused,
  and a delivery checks the address again before it connects, failing the
  attempt without connecting when the name now resolves to one. Rotating the
  secret in the panel shows the new one. Until a partner sets its own URL, its events go to the demo receiver,
  which verifies and lists them, so the platform can be tried with no server
  of the partner's. The partner panel can make it fail a percentage of the
  deliveries at random, to watch the retries.
  """

  @impl true
  @spec spec() :: OpenApi.t()
  def spec do
    %OpenApi{} = internal = ApiSpec.spec()
    paths = partner_paths(internal.paths)

    %OpenApi{
      internal
      | openapi: "3.1.0",
        info: %{internal.info | title: "Loyalty Engine Partner API", description: guide()},
        paths: paths,
        components: components(internal.components, paths),
        extensions: %{"webhooks" => webhooks()}
    }
  end

  @doc """
  The guide of the reference, with the webhooks' delivery policy in force:
  their signature's tolerance, the time limit of an answer, and the retries.
  """
  @spec guide() :: String.t()
  def guide do
    policy = Webhooks.delivery_policy()
    delays = Enum.map(policy.retry_delays_s, &duration/1)
    total_hours = round(Enum.sum(policy.retry_delays_s) / 3_600)

    @guide_start <>
      """
      Reject a timestamp more than #{duration(policy.signature_tolerance_s)} from
      your clock, which bounds replays, and compare signatures in constant time;
      the libraries do both.

      ### Answering

      Answer any `2xx` within #{duration(policy.response_timeout_s)} to accept the
      event; any other status, a timeout, or a connection error fails the
      attempt. Accept it quickly and do slow work afterwards.

      ### Retries

      A failed attempt is retried after a wait, in turn: #{enumerate(delays)},
      #{policy.max_attempts} attempts in about #{total_hours} hours, so an outage
      of a day loses nothing. After the last one the event is `failed`.
      """ <> @guide_end
  end

  defp enumerate(items) do
    {init, [last]} = Enum.split(items, -1)
    Enum.join(init, ", ") <> ", and " <> last
  end

  # A number of seconds in its largest whole unit, such as "5 minutes".
  defp duration(seconds) do
    {count, unit} =
      Enum.find_value([hour: 3_600, minute: 60], {seconds, :second}, fn
        {unit, size} when rem(seconds, size) == 0 -> {div(seconds, size), unit}
        _larger -> nil
      end)

    "#{count} #{unit}#{if count == 1, do: "", else: "s"}"
  end

  @doc """
  Whether the partner's document describes the route: the health check, and
  the routes a partner's API key reaches, of the `partner_scoped` and
  `any_caller` pipelines, which admit API keys (D47, D71).
  """
  @spec partner_route?(%{verb: atom(), path: String.t()}) :: boolean()
  def partner_route?(%{path: "/api/health"}), do: true

  def partner_route?(%{verb: verb, path: path}) do
    sample = String.replace(path, ~r/:\w+/, "x")
    method = verb |> Atom.to_string() |> String.upcase()

    case Phoenix.Router.route_info(LoyaltyEngineApi.Router, method, sample, nil) do
      %{pipe_through: pipelines} -> Enum.any?([:partner_scoped, :any_caller], &(&1 in pipelines))
      :error -> false
    end
  end

  defp partner_paths(paths) do
    reached =
      for %{verb: verb, path: path} = route <- LoyaltyEngineApi.Router.__routes__(),
          partner_route?(route),
          do: {verb, String.replace(path, ~r/:(\w+)/, "{\\1}")}

    for {path, %PathItem{} = item} <- paths,
        item = only_reached(item, path, reached),
        item != nil,
        into: %{},
        do: {path, item}
  end

  defp only_reached(item, path, reached) do
    item =
      Enum.reduce(@verbs, item, fn verb, item ->
        Map.update!(item, verb, &reached_operation(&1, {verb, path} in reached))
      end)

    if Enum.any?(@verbs, &Map.fetch!(item, &1)), do: item
  end

  defp reached_operation(%Operation{} = operation, true), do: for_partner(operation)
  defp reached_operation(_operation, _reached), do: nil

  # The health check stays public, without security.
  defp for_partner(%Operation{security: public} = operation) when public in [nil, []],
    do: operation

  defp for_partner(%Operation{} = operation) do
    %Operation{
      operation
      | security: [%{"apiKey" => []}],
        parameters: Enum.reject(operation.parameters, &(to_string(&1.name) in @internal_headers))
    }
  end

  # Only the schemas the partner's operations and webhooks refer to, so no
  # internal resource is published.
  defp components(%Components{} = components, paths) do
    schemas = components.schemas
    used = referenced(%{"paths" => OpenApi.to_map(paths), "webhooks" => webhooks()}, schemas)

    %Components{
      components
      | schemas: Map.take(schemas, used),
        securitySchemes: %{
          "apiKey" => %SecurityScheme{
            type: "http",
            scheme: "bearer",
            description: "The partner's API key, created in the partner panel"
          }
        }
    }
  end

  # The schemas the document refers to, and those they refer to in turn.
  defp referenced(document, schemas, found \\ []) do
    case refs(document) |> Enum.uniq() |> Kernel.--(found) do
      [] ->
        found

      new ->
        nested = for name <- new, Map.has_key?(schemas, name), do: OpenApi.to_map(schemas[name])
        referenced(nested, schemas, found ++ new)
    end
  end

  defp refs(%{"$ref" => "#/components/schemas/" <> name} = map),
    do: [name | refs(Map.delete(map, "$ref"))]

  defp refs(%{} = map), do: Enum.flat_map(Map.values(map), &refs/1)
  defp refs(list) when is_list(list), do: Enum.flat_map(list, &refs/1)
  defp refs(_value), do: []

  defp webhooks do
    Map.new(
      [
        {"transaction.earned", "An earn of points", transaction_schema()},
        {"transaction.redeemed", "A redemption of points", transaction_schema()},
        {"transaction.reversed", "A reversal of an earn or a redemption", transaction_schema()},
        {"import.completed", "The end of an import", import_schema()}
      ],
      fn {type, summary, data} -> {type, %{"post" => delivery(type, summary, data)}} end
    )
  end

  defp delivery(type, summary, data) do
    %{
      "summary" => summary,
      "description" =>
        "Sent to the partner's endpoint when it is recorded, signed; see the guide on verifying and answering.",
      "parameters" => [
        header(
          "webhook-id",
          "The event's id, the same in every attempt: drop one already processed"
        ),
        header("webhook-timestamp", "When the attempt was sent, in Unix seconds"),
        header("webhook-signature", "`v1,` and the Base64 HMAC-SHA256 of id.timestamp.body")
      ],
      "requestBody" => %{
        "required" => true,
        "content" => %{"application/json" => %{"schema" => event_schema(type, data)}}
      },
      "responses" => %{
        "2XX" => %{"description" => "The event is accepted"},
        "default" => %{"description" => "The attempt failed and is retried"}
      }
    }
  end

  defp header(name, description),
    do: %{
      "name" => name,
      "in" => "header",
      "required" => true,
      "description" => description,
      "schema" => %{"type" => "string"}
    }

  defp event_schema(type, data) do
    %{
      "type" => "object",
      "required" => ["id", "type", "timestamp", "data"],
      "properties" => %{
        "id" => %{"type" => "string", "description" => "The event's id, `evt_…`, as `webhook-id`"},
        "type" => %{"type" => "string", "enum" => [type]},
        "timestamp" => %{"type" => "string", "format" => "date-time"},
        "data" => data
      }
    }
  end

  defp transaction_schema do
    string = %{"type" => "string"}
    uuid = %{"type" => "string", "format" => "uuid"}
    nullable = &%{"type" => [&1, "null"]}

    %{
      "type" => "object",
      "description" => "The transaction, as `GET /api/v1/transactions/{id}` renders it",
      "required" => ["id", "kind", "insertedAt", "entries"],
      "properties" => %{
        "id" => uuid,
        "kind" => %{"type" => "string", "enum" => ["earn", "redeem", "reversal"]},
        "reason" => nullable.("string"),
        "externalReference" => nullable.("string"),
        "insertedAt" => %{"type" => "string", "format" => "date-time"},
        "reverses" => %{
          "type" => ["string", "null"],
          "format" => "uuid",
          "description" => "The id of the reversed transaction, for a reversal"
        },
        "member" => %{
          "type" => ["object", "null"],
          "properties" => %{"id" => uuid, "customerReference" => string}
        },
        "entries" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "properties" => %{
              "account" => uuid,
              "currency" => string,
              "amount" => %{"type" => "integer"}
            }
          }
        }
      }
    }
  end

  defp import_schema do
    count = &%{"type" => "integer", "minimum" => 0, "description" => &1}

    %{
      "type" => "object",
      "description" => "The import, as `GET /api/v1/imports/{id}` renders it",
      "required" => ["id", "totalRows", "appliedRows", "failedRows", "insertedAt"],
      "properties" => %{
        "id" => %{"type" => "string", "format" => "uuid"},
        "totalRows" => count.("The file's customers and operations"),
        "appliedRows" => count.("The rows applied"),
        "failedRows" => count.("The rows that failed"),
        "insertedAt" => %{
          "type" => "string",
          "format" => "date-time",
          "description" => "When the file was uploaded"
        }
      }
    }
  end
end
