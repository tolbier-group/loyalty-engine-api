# Architecture

This document describes the structure, responsibilities, and invariants of the
backend. It separates what exists today from what is planned. See
[the design decisions](DECISIONS.md) for the reasoning.

## Current state

The repository contains the Phoenix umbrella, trimmed from the generated
scaffold as described in
[D10](DECISIONS.md#d10-trim-the-scaffold-pin-versions-and-set-the-first-boundaries).
The domain has the `Members` context, which owns the global members and,
since step 7.7, the partners' enrolments of them, the `Ledger`
context, which owns programs, wallets, and the points ledger, the `Identity`
context, which owns users and their sign-in since step 7.5, the `Partners`
context, which owns the partners since step 7.6, and the operational `Health`
capability. The API exposes the readiness health endpoint, since step 5.4 the
member and wallet endpoints, since step 7.5 sign-in and the current user, and
since step 7.6 the partner's programs. Since step 7.6 every ledger operation
acts for one partner (D45), and since step 7.7 partners enrol their customers
and reach only those members (D46).

### The whole application on one poster

[`architecture/poster.pdf`](architecture/poster.pdf), since step 11.39, draws
the whole application on 16 A4 portrait pages, to lay out 4 by 4: one band
per context, and one for the platform's processes, and one column per layer,
from the endpoints and the supervised OTP services through the facades, the
use cases, the ports, and the adapters to the tables and the external
services; [`poster.svg`](architecture/poster.svg) holds it whole, for the
screen. `bin/architecture-poster` generates it from the code (D75), and the
test suite fails when it falls behind.

### Applications

| Application | Contents today |
| --- | --- |
| `loyalty_engine` | `Infrastructure.Repo`, `Config`, `Page`, `PublicId`, `Transaction`, and `EncryptedBinary`, the `Members`, `Ledger`, `Identity`, `Partners`, `Audit`, `Webhooks`, and `Imports` contexts, and the `Health` capability, each with its ports and adapters, and the `loyalty_engine.create_user`, `loyalty_engine.create_partner`, and `loyalty_engine.seed_members` Mix tasks |
| `loyalty_engine_api` | Endpoint, `/api` router scopes, the health, members, wallets, programs, transactions, sessions, and users controllers, the `Auth` and `PartnerScope` plugs, the sign-in rate limit, and the shared JSON:API code |

`loyalty_engine_api` depends on `loyalty_engine`. The domain application does
not depend on Phoenix or on the API application. It does declare
`phoenix_pubsub`, a library that is independent from the Phoenix web framework.
Only the domain application declares the repository and prepares the database:
the API application has no direct Ecto dependency or configuration.

The top level of `lib/loyalty_engine/` holds the capabilities, each a facade and
a folder: `members`, `ledger`, `identity`, `partners`, `audit`, `webhooks`,
and `health`. It also holds
`application.ex`, the OTP entry point, and `release.ex`, whose
`LoyaltyEngine.Release.migrate/0` runs the migrations from a release, where Mix
is not available, and whose `create_user/2` creates a user there, as the
`loyalty_engine.create_user` Mix task does in development, with `partner:` for a
partner user. Its `create_partner/2` onboards a partner with its first program
and, with `user:`, its first partner user, together, as
`loyalty_engine.create_partner` does; neither emails the user (D51). Both
commands print their errors to standard error and return them. Its
`seed_members/2` enrols fake customers of a partner it is given, without notices,
through the `Members` facade, as `loyalty_engine.seed_members` does in
development; it skips those already enrolled, so it can run again. Shared
modules that are not a capability live under `infrastructure/`: the Ecto
repository,
`LoyaltyEngine.Infrastructure.Repo`, the configuration reader,
`LoyaltyEngine.Infrastructure.Config`, and `Infrastructure.Mailer`, the Swoosh
mailer of every email, from "Loyalty Engine" at `MAIL_FROM`. Migrations stay in
`priv/repo/`, which Ecto derives from the repository name.

Since step 11.10 each context's tables live in a PostgreSQL schema named after
it, `members`, `ledger`, `identity`, `partners`, `audit`, `webhooks`, and
`imports`, without a prefix that repeats it, such as `webhooks.events` (D69).
Each Ecto schema sets its `@schema_prefix`, so queries, joins across contexts,
and `insert_all` find their tables, and SQL written by hand names the schema.
Oban's tables live in an `oban` schema, named by its `prefix` option. The
connection's search path stays `public`, which holds only Ecto's
`schema_migrations`. [The data model](DATA_MODEL.md#current-state) lists
the tables of each schema.

```mermaid
flowchart LR
  API[loyalty_engine_api] -->|in_umbrella dependency| Domain[loyalty_engine]
  Domain --> Repo[LoyaltyEngine.Infrastructure.Repo]
  Repo --> DB[(PostgreSQL)]
```

### Supervision

Each application has its own supervisor with a `:one_for_one` strategy. OTP
starts `loyalty_engine` before the application that depends on it.

```mermaid
flowchart TB
  DomainSup[LoyaltyEngine.Supervisor] --> Repo[LoyaltyEngine.Infrastructure.Repo]
  DomainSup --> PubSub[Phoenix.PubSub]
  DomainSup --> Oban[Oban, queue webhooks]
  Oban --> Worker[DeliveryWorker jobs]
  DomainSup --> PipelineSup[Imports.PipelineSupervisor, one for all]
  PipelineSup --> Arrivals[RowArrivals, LISTEN import_rows_pending]
  PipelineSup --> Pipeline[Imports.Pipeline, Broadway]
  PipelineSup --> Watchdog[Pipeline.Watchdog]
  Pipeline --> Producer[1 Producer, GenStage]
  Pipeline --> Processors[4 processors]
  Pipeline --> Batcher[1 batcher and its batch processor]
  ApiSup[LoyaltyEngineApi.Supervisor] --> RateLimit[LoyaltyEngineApi.RateLimit, ETS]
  ApiSup --> Inbox[DemoReceiver.Inbox]
  ApiSup --> Endpoint[LoyaltyEngineApi.Endpoint]
  SwooshSup[Swoosh.Supervisor] --> Mailbox[local mailbox storage, development]
```

`LoyaltyEngineApi.RateLimit` is a Hammer counter in ETS, cleaned every ten
minutes; it starts before the endpoint that uses it. Since step 8.5
`DemoReceiver.Inbox` keeps in memory what the demo receiver got, before the
endpoint too. Swoosh, a dependency of
the domain, starts its own application, which keeps the local mailbox in
development and nothing in test and production.

Oban starts after the repository, which its jobs read (D62): it runs the
`webhooks` queue, 10 jobs at a time, retries each failed delivery with its
backoff, and its pruner deletes the finished jobs after a week. In tests Oban
runs in `:manual` mode: jobs are inserted and the tests run them with
`Oban.Testing`, one job with `perform_job/3`, or the queue with its retries
with `Oban.drain_queue/1`.

Since step 10.3 the imports' [pipeline](#imports) starts last, after the
repository and Oban, so on shutdown it stops first and drains the rows it has.
In tests the `start_pipeline` setting leaves it out, and the tests of the
pipeline start their own.

The endpoint is configured to use the PubSub server started by the domain
application. No application code publishes or subscribes to events.

### Boundaries

`Boundary` runs as a compiler in both applications.

```mermaid
flowchart LR
  API[LoyaltyEngineApi boundary] -->|deps| Domain[LoyaltyEngine boundary]
  Domain -. checked, not allowed .-> API
  ConnCase[ConnCase, test support] -->|sandbox setup| DataCase[DataCase boundary]
  Helpers[test_helper.exs files] -->|manual mode| DataCase
  DataCase -->|checks disabled| Repo[LoyaltyEngine.Infrastructure.Repo]
```

Each boundary exports its root module. The domain also exports the `Health`,
`Members`, `Ledger`, `Identity`, `Partners`, `Audit`, `Webhooks`, `Imports`, and
`Settings` facades, so the API may use them, but not internal modules such as
`Repo`, ports, or adapters. Inside the domain, `Members`, `Ledger`, `Identity`,
`Partners`, `Audit`, `Webhooks`, `Imports`, `Bridges`, `Health`, and
`Infrastructure` are boundaries too: `Webhooks` depends on `Audit`, `Imports`,
`Ledger`, `Members`, and `Infrastructure`; `Bridges` on `Identity`, `Imports`, `Ledger`,
`Members`, `Partners`, and `Webhooks`, whose facades it bridges, and nothing
depends on it but the configuration, so neither `Ledger` nor `Imports` depends
on `Webhooks` (D62); `Members` depends on `Audit`, `Ledger`, `Partners`, and
`Infrastructure`, `Partners` on `Audit`, `Identity`, `Ledger`, and
`Infrastructure` to onboard a partner (D51) and record its changes, `Imports` on
`Audit`, `Members`, `Ledger`, and `Infrastructure`, `Ledger` on `Audit`, which
records its movements, and on `Infrastructure`, `Identity` on `Audit` and
`Infrastructure`, `Audit` and `Health` only on `Infrastructure`, `Settings` on
`Identity`, `Imports`, `Infrastructure`, `Ledger`, and `Webhooks`, whose limits
it gathers (D71), `Identity` exports its `User` and `UserToken` entities,
`Ledger` its `Program`, `Wallet`, `Transaction`, `Discrepancy`, and its
`Ports.MovementNotifier` and `Ports.MemberLookup`, `Webhooks` its `Endpoint`,
`Event`, `Attempt`, `Signature`, and `DeliveryPolicy`, `Members` its `Member`
and `Enrolment`, `Partners` its `Partner`, `Audit` its `Actor` and `Entry`,
`Imports` its `Import`, `PipelineSupervisor`, and its
`Ports.CompletionNotifier`, and `Infrastructure` exports `Repo`, `Config`,
`Mailer`, `Outage`, `Page`, `PublicId`, `Transaction`, and `EncryptedBinary`.
The domain boundary checks the API application explicitly, so a domain reference
to an API module is a `Boundary` violation. Violations are compiler warnings,
which fail the build only with `--warnings-as-errors`. In that mode, a domain
reference to the API also fails earlier, because Elixir cannot find the module
from the domain application. `DataCase` is a top-level boundary without checks,
compiled only for tests. Both test helpers enable the manual sandbox through it,
so they do not name `Repo`. `ConnCase` also makes the audit log's doubles use
its real store through `DataCase.stub_audit_log/0`, since every successful write
of the API records an entry (D74), and the movements' notifier use the real
webhooks adapters through `DataCase.stub_webhooks/0`, so every partner
registered in a test gets its endpoint and every movement of the API notifies as
in production (D62). The demo partner's endpoint comes from the migrations, as
every existing partner's, so no test creates it; tests that change an endpoint
register a partner of their own.

### HTTP behavior

The endpoint parses only JSON request bodies. First, since step 8.5, the
`DemoReceiver` plug answers its own path, which takes plain JSON outside the API
(see Webhooks). Before parsing, `JsonApi.ContentType` answers `415` to any
request with a body whose `Content-Type` is not exactly
`application/vnd.api+json`, so such a body is never decoded. Since step 10.2 its
`:exceptions` option gives `POST /api/v1/imports` another type,
`application/jsonl`, which the parsers pass unread to the controller. It keeps
no server-side session state of Plug: sign-in sessions are database rows, sent
in the `le_session` cookie (D42). It serves no static files. Debug error pages
are disabled in development, so errors use the same renderer as in the other
environments. Since step 11.21 Phoenix replaces with `[FILTERED]` the value of
every logged parameter whose name holds `password`, `token`, `secret`, or
`key`, in lower or capitalized form, such as `apiKey` or `webhookSecret`
(`config/config.exs`). Production logs at `info`, which leaves the parameters
out anyway; the filter keeps them out at `debug` too.

The router serves the resources under `/api/v1` and the health check at
`/api/health`, unversioned, where Fly.io probes it (D42). The unversioned
resource routes of the transition (D43) were removed in step 7.4, once the web
client moved to `/api/v1`, so `/api/members` answers `404`. Every scope uses a
pipeline that accepts `json` and `jsonapi`, the format registered for
`application/vnd.api+json`. An `Accept` header that admits neither gets `406`.
Errors raised by the endpoint, such as an unknown route or a malformed body, are
rendered by `LoyaltyEngineApi.JsonApi.ErrorJSON` as a JSON:API error document,
with the `errors` array of
[D17](DECISIONS.md#d17-define-the-jsonapi-documents-errors-and-content-negotiation)
and a code taken from the status, such as `not_found` or `bad_request`.

### API description

The API describes itself with an OpenAPI 3 document built by `open_api_spex`
from the code, as decided in
[D40](DECISIONS.md#d40-describe-the-api-with-a-generated-openapi-document):

- Each controller declares an operation per action, with its parameters,
  request document, and one response per status it answers. The operation ids
  are the use case names, such as `earnPoints`.
- Each capability's `open_api.ex` defines its `OpenApi` module, which nests
  one schema module per resource or document, such as
  `Members.OpenApi.MemberDocument`. They are built with the JSON:API helpers
  of `JsonApi.OpenApiSchema`, and their objects reject undocumented members.
  `json_api/open_api.ex` holds the shared ones, such as
  `JsonApi.OpenApi.ErrorDocument`, which describes every error.
- `LoyaltyEngineApi.ApiSpec` is the internal document: it collects the
  operations from the routes it documents, `/api/v1` and `/api/health`;
  `documented_route?/1` leaves out the documents and their reference pages.
  The `api` pipeline puts it in the connection, so the HTTP tests check every
  response against it. It is served only in development, at
  `GET /dev/api/openapi` and its Scalar page `GET /dev/api/docs`, under the
  development routes, as decided in
  [D63](DECISIONS.md#d63-publish-a-partner-api-reference-apart-from-the-internal-one).
- `LoyaltyEngineApi.PartnerApiSpec` is the public document, derived from the
  internal one: the health check and the operations a partner's API key reaches,
  the routes of the `partner_scoped` and `any_caller` pipelines as
  `partner_route?/1` finds them, without the operators' `X-Partner-Id` header
  nor the session's `X-CSRF-Token`, authenticated by the API key alone, and with
  only the schemas they refer to. It is OpenAPI 3.1, the first version with
  `webhooks`: it adds the four events a partner receives, with their signature
  headers and payload, and its description is the partner's guide to them. Since
  step 11.12 `guide/0` writes the guide's delivery policy, the signature's
  tolerance, the answer's time limit, and the retries, from
  `Webhooks.delivery_policy/0`, and the schemas take a movement's largest amount
  and a key's most address ranges from the domain (D71). `GET /api/openapi`
  renders it, through its own pipeline, and `GET /api/docs`, outside the
  pipelines, serves the Scalar page that loads it. Since step 11.20 that page
  loads one exact Scalar file with Subresource Integrity, and its Content
  Security Policy header runs only that file and the page's inline mount, by
  its hash (D63); the Pages reference carries the same policy as a `meta`
  element.
- `mix openapi.export` writes both, to `apps/loyalty_engine_api/openapi.json`
  and `openapi.partner.json`, which are committed, and `mix quality` fails
  when either file differs from the code.
- The specification documents; it does not validate requests. `Params` and
  the domain's requests keep validating them, with their own error codes.

```mermaid
flowchart LR
  Controllers[Controllers: operations] --> ApiSpec[LoyaltyEngineApi.ApiSpec]
  Schemas[Capability open_api.ex and JsonApi.OpenApiSchema] --> Controllers
  Router[Router] --> ApiSpec
  ApiSpec -->|partner routes, webhooks, guide| PartnerApiSpec[LoyaltyEngineApi.PartnerApiSpec]
  PartnerApiSpec -->|GET /api/openapi| Json[Partner OpenAPI JSON]
  Json -->|loaded by| Scalar[GET /api/docs: Scalar page]
  ApiSpec -->|development only| Internal[GET /dev/api/openapi and /dev/api/docs]
  ApiSpec -->|mix openapi.export| File[openapi.json]
  PartnerApiSpec -->|mix openapi.export| PartnerFile[openapi.partner.json]
  ApiSpec -->|assert_documented| Tests[HTTP tests]
```

The HTTP application follows the same layout rules as the domain:

```text
apps/loyalty_engine_api/lib/loyalty_engine_api/
  application.ex, endpoint.ex, router.ex   OTP and Phoenix entry points
  cors.ex                                  CORS policy of the endpoint
  api_spec.ex                              internal OpenAPI document (D40)
  partner_api_spec.ex                      partner's OpenAPI document (D63)
  api_docs/controller.ex                   Scalar page of the API reference
  health/controller.ex, open_api.ex        one folder per capability
  members/
    controller.ex                          calls Members, chooses the status
    params.ex                              parses the creation document
    json.ex                                builds the members documents
    open_api.ex                            OpenAPI schemas of its documents
  wallets/
    controller.ex                          calls Ledger and Members
    json.ex                                builds the wallets documents
    open_api.ex                            OpenAPI schemas of its documents
  transactions/                            ledger actions (D35)
    controller.ex                          earn, redeem, reverse, show, index
    params.ex                              documents and Idempotency-Key
    json.ex                                builds the transactions documents
    open_api.ex                            OpenAPI schemas of its documents
  accounts/json.ex, open_api.ex            account resources, included only
  webhook_endpoint/                        the partner's endpoint (D62)
    controller.ex, json.ex, open_api.ex    show, set, rotate its secret
  webhook_events/                          the partner's events (D62)
    controller.ex, json.ex, open_api.ex    list, show, redeliver
  imports/                                 the partner's files (D68)
    controller.ex, json.ex, open_api.ex    upload one
  demo_receiver.ex                         endpoint plug: a partner's stand-in
  demo_receiver/inbox.ex                   what it received, in memory
  json_api/                                shared JSON:API code (D18)
    document.ex                            reads a request document's data
    response.ex                            media type, documents, and errors
    query.ex                               page and unknown query parameters
    content_type.ex                        endpoint plug: 415 before parsing
    error.ex, error_json.ex                error objects and raised errors
    pagination.ex                          collection links and meta
    open_api.ex, open_api_schema.ex        error schema and OpenAPI helpers
apps/loyalty_engine_api/openapi.json       exported internal OpenAPI document
apps/loyalty_engine_api/openapi.partner.json  exported partner document
apps/loyalty_engine_api/requests/          manual requests, one file per use case
  api_docs/, health/, members/, ledger/{wallets,movements,transactions}/,
  webhooks/, imports/
```

- Each capability of the domain has a folder with its HTTP code.
- `json_api/` holds what all capabilities share, as `infrastructure/` does in
  the domain. There is no folder by technical category, such as `controllers/`.
- Controllers answer the domain's reasons and field error codes, and no module
  of the HTTP application names Ecto: since step 8.14 the one id it makes, a
  demo delivery's, comes from `JsonApi.ResourceId`, a UUID version 4.
  `JsonApi.Response.send_common_error/2` answers once the reasons every
  capability shares, since step 8.11: `400` for a bad request,
  an invalid page, or a client-generated id, `404` for a resource not found,
  and `409` for a request document of another type, naming the endpoint's.
  A creation whose ids the server generates, of members, transactions, and
  partners, answers a client-generated id `403` itself.
- `requests/` has one `.http` file per use case with an endpoint, in folders
  that follow the domain's contexts and capabilities, with every scenario of
  the use case, as decided in
  [D39](DECISIONS.md#d39-keep-a-requests-file-for-every-use-case).
  `mix requests` runs them all against a throwaway server and database, and
  CI runs it on every pull request (D41).

### Health check

`GET /api/health` reports readiness, with the contract defined in
[D8](DECISIONS.md#d8-expose-a-single-readiness-health-endpoint). `Health` is an
operational capability rather than a business context.

```mermaid
flowchart LR
  Client[Client or platform] -->|GET /api/health| Controller[LoyaltyEngineApi.Health.Controller]
  Controller --> Facade[LoyaltyEngine.Health]
  Facade --> UseCase[Health.UseCases.CheckReadiness]
  UseCase -->|check| Port[Health.Ports.DatabaseChecker]
  Adapter[Health.Adapters.Ecto.DatabaseProbe] -. implements .-> Port
  Adapter -->|SELECT 1, in a task| Repo[LoyaltyEngine.Infrastructure.Repo]
  Repo --> DB[(PostgreSQL)]
```

| `Health.check_readiness/0` result | HTTP response |
| --- | --- |
| `:ok` | `200` with `{"meta": {"status": "ok"}}` |
| `{:error, :unavailable}` | `503` with a `service_unavailable` error document |

- Both responses use `Content-Type: application/vnd.api+json`, without
  parameters, and `Cache-Control: no-store`.
- `config :loyalty_engine, LoyaltyEngine.Health, database_checker: ...` selects
  the adapter. The facade delegates to the `CheckReadiness` use case, which
  reads the adapter and the time limit with
  `LoyaltyEngine.Infrastructure.Config.fetch!/2` on each call.
- `Health` is its own boundary, like the contexts: it depends only on
  `Infrastructure` and exports nothing but its facade.
- The use case passes the readiness time limit, `readiness_time_limit_ms`, to
  the port as `check(time_limit_ms)`. `HEALTH_CHECK_TIMEOUT_MS` sets it, and it
  is `2000` when unset.
- The adapter runs the query in a task and reports `{:error, :unavailable}`
  after that limit, because the query timeout does not bound the wait for a
  free connection.
- In tests, the configured adapter is `LoyaltyEngine.Health.DatabaseCheckerMock`,
  a Mox double of the port. Each test sets its own expectation, for example an
  unavailable database, and the end-to-end `200` test uses the Ecto adapter
  through `Mox.stub_with/2`. The Ecto adapter is also tested directly against
  the PostgreSQL test database.

### Members and wallets endpoints

The member and wallet endpoints call only the domain facades and follow the
documents and errors of D17 and the pagination of
[D18](DECISIONS.md#d18-paginate-collections-and-share-the-jsonapi-code). No
endpoint or relationship assumes that a member has exactly one wallet, although
the domain has one per member today (D16).

```mermaid
flowchart LR
  Client[API client] --> Router
  Router --> Members[Members.Controller]
  Router --> Wallets[Wallets.Controller]
  Members --> Params[Members.Params]
  Members -->|enrol, list_members, fetch_member| MembersContext[LoyaltyEngine.Members]
  Members -->|list_wallets_by_members| Ledger
  Wallets -->|fetch_wallet, list_wallets| Ledger[LoyaltyEngine.Ledger]
  Members --> Shared[JsonApi: Query, Response, Error, Pagination]
  Wallets --> Shared
```

| Request | Facade | Success |
| --- | --- | --- |
| `POST /api/v1/members` | `Members.enrol/3` | `201`, `Location`, and the member |
| `GET /api/v1/members` | `Members.list_members/2` | `200`, a page of the partner's members, `links`, and `meta.total` |
| `GET /api/v1/members/:id` | `Members.fetch_member/2` | `200` and the member, or `404` for a member the partner did not enrol |
| `GET /api/v1/members/:id/wallets` | `Members.fetch_member/2`, then `Ledger.list_wallets/3`; `404` for a member the partner did not enrol or without wallets | `200`, a page of the member's wallets, `links`, and `meta.total` |
| `GET /api/v1/wallets/:id` | `Ledger.fetch_wallet/2` | `200` and the wallet |

| Domain result or request problem | Status and `code` |
| --- | --- |
| `{:error, {:invalid, errors}}` | `422`, one error per field with `required`, `too_long`, or `invalid_format` and `source.pointer` |
| `{:error, :already_enrolled}` | `422` `taken` on `/data/attributes/email` |
| `{:error, :customer_reference_taken}` | `422` `taken` on `/data/attributes/customerReference` |
| `{:error, :not_found}` | `404` `not_found`, also for an id that is not a UUID |
| `{:error, :invalid_page}`, an invalid page value, or an unknown query parameter | `400` `bad_request` |
| A document without `data` of type `members` | `400` `bad_request`, or `409` `conflict` for another type |
| A client-generated `id` | `403` `client_generated_id` |
| A body without `Content-Type: application/vnd.api+json` | `415` `unsupported_media_type` |
| `{:error, :wallet_exists}` or `{:error, :partner_not_found}`, which a new member and the scope cannot cause | `500` `internal_server_error` |

- A `members` resource is a partner's enrolment of a member (D46): its `id` is
  the member's public id, and `customerReference` and `name` are what the
  partner gave, and `email` is the member's. It has a `wallets` relationship with
  the identifiers of the member's wallets in `data` and a `related` link to
  `/api/v1/members/:id/wallets`, and `links.self`. Member documents include those
  wallets in the top-level `included` array, each with its `links.self`
  `/api/v1/wallets/:id`. The members controller reads the wallets of a whole page
  with one `Ledger.list_wallets_by_members/2` call. A
  `wallets` resource has a `member` relationship with only `data`, the
  member's public id, an `accounts` relationship with its balances, and
  `links.self` `/api/v1/wallets/:id`. Wallet and member documents include the
  `accounts` resources, one per program, with `currency` and `balance` (D35):
  only those of the caller's partner's programs (D45). Since step 7.7 the
  member endpoints reach only the partner's enrolments (D46).
- Every `id` is a public id; the internal member id never appears in a response.
- `JsonApi.Query` turns `page[number]` and `page[size]` into integers, and
  the domain validates their range with `Infrastructure.Page`. The pagination
  links are relative paths that keep the page size; `prev` and `next` are
  `null` on the first and last pages.
- Every response uses `Content-Type: application/vnd.api+json` without
  parameters, through `JsonApi.Response`, as the health endpoint does.

### Activity endpoint

Since step 7.11 `GET /api/v1/activity`, in the `partner_scoped` pipeline,
summarizes the partner's activity in one `activities` resource whose id is the
partner's (D50). The controller composes
`Members.count_enrolments_by_partners/1` for `memberCount` and
`Ledger.summarize_activity/1`, whose `ActivitySummarizer` port `LedgerStore`
implements with one aggregate query. It has no transactions since step 8.13:
`GET /api/v1/transactions` pages them.

```mermaid
flowchart LR
  C[Activity.Controller] -->|memberCount| M[Members.count_enrolments_by_partners]
  C -->|programs| L[Ledger.summarize_activity]
  L --> T[totals_by_program: one aggregate over programs, accounts, and entries]
```

- **Net totals.** Per program, `earned` is minus the sum of the entries of
  its issuance account and `redeemed` the sum of its redemption account's, so
  a reversal subtracts from what it reverses; `outstanding` is the sum of its
  member balances, and `earned - redeemed = outstanding`.
- **Latest transactions** are included with the member accounts they touch,
  rendered as in the transaction endpoints, and since step 7.16 with those
  accounts' wallets, once each, whose `member` relationship names the member;
  a wallet's history has the rest.
- **Scope.** Only the partner's programs and the transactions with an entry
  in them count, as for every partner route (D45).

### Settings endpoint

Since step 11.12 `GET /api/v1/settings`, in the `any_caller` pipeline, which
authenticates an API key or any user's session or personal token and needs no
partner, answers the API's limits in force as the singleton `settings` whose
id is `current` (D71). `LoyaltyEngine.Settings.current/0` gathers them from
the facades of the contexts that apply them and from `Infrastructure.Page`,
so configured values are included (D70). The partner API's reference
documents it.

```mermaid
flowchart LR
  C[Settings.Controller] --> S[LoyaltyEngine.Settings.current]
  S -->|webhooks| W[Webhooks.delivery_policy]
  S -->|imports| I[Imports.max_bytes, max_lines, max_line_bytes]
  S -->|pagination| P[Infrastructure.Page.default_size, max_size]
  S -->|movements| L[Ledger.max_amount]
  S -->|apiKeys| K[Identity.max_allowed_ips]
  S -->|personalTokens| T[Identity.personal_token_validity_s, max_personal_token_days]
```

It describes the API, not the caller: clients read it to adapt, and keep
their own choices in their code. A query parameter answers `400`, and a
request without credentials `401`.

### Ledger endpoints

The ledger actions and the transactions they create follow
[D35](DECISIONS.md#d35-expose-the-ledger-through-action-routes-that-create-transactions).
Every action requires the `Idempotency-Key` header of D28, takes a document of
type `transactions`, and answers `201` with the transaction, its `Location`,
and the member accounts it touched, with their current balance, in
`included`. A retry with the same key and request gets the same answer.

```mermaid
sequenceDiagram
  participant P as Partner
  participant C as Transactions.Controller
  participant L as LoyaltyEngine.Ledger
  P->>C: POST /api/v1/wallets/:id/earn, Idempotency-Key
  C->>C: Params: document of type transactions and the key
  C->>L: earn_points(partner_id, attrs)
  L-->>C: {:ok, transaction}, new or replayed
  C-->>P: 201, Location /api/v1/transactions/:id, accounts included
```

| Request | Facade | Success |
| --- | --- | --- |
| `POST /api/v1/wallets/:id/earn` | `Ledger.earn_points/3` | `201`, `Location`, the transaction, and the member account |
| `POST /api/v1/wallets/:id/redeem` | `Ledger.redeem_points/3` | `201`, `Location`, the transaction, and the member account |
| `POST /api/v1/transactions/:id/reversal` | `Ledger.reverse_transaction/3` | `201`, `Location`, the reversal, and the member accounts |
| `GET /api/v1/transactions/:id` | `Ledger.fetch_transaction/2` | `200` and the transaction |
| `GET /api/v1/wallets/:id/transactions` | `Ledger.list_transactions/3`; `404` for an unknown wallet | `200`, a page of transactions newest first, their member accounts, `links`, and `meta.total` |
| `GET /api/v1/transactions` | `Ledger.list_partner_transactions/2` (D61) | `200`, a page of the partner's transactions newest first, their member accounts, wallets, and `members`, `links`, and `meta.total` |
| `GET /api/v1/programs` | `Ledger.list_programs/2` | `200`, a page of the partner's `programs` with `name` and `currency`, `links`, and `meta.total` |

Since step 7.26 `GET /api/v1/transactions` lists every transaction of the
partner, a page at a time, newest first by insertion time and then by id
(D61). `LedgerStore.list_partner_transactions/2` shares the ordering and the
page with the wallet history, over the partner's transactions, and
`Transactions.JSON.partner_index/1` includes the member accounts and their
wallets once each, with the helper the activity uses, so a client reaches
each transaction's member.

Since step 7.27 the page also includes those members as the partner enrolled
them, as `members` resources the same as `GET /api/v1/members` renders, with
their customer reference, name, and email, and their wallets in the partner.
The controller takes the members' public ids from the wallets with
`Transactions.JSON.member_ids/1`, reads their enrolments with
`Members.list_members_by_ids/2`, through `MemberDirectory.list_enrolments_of/2`,
which reads only the partner's enrolments, and their wallets with
`Ledger.list_wallets_by_members/2`; `Members.JSON.included_members/2` renders
them, and the included resources appear once each.

D35 lists how each domain error maps to a status and a code. A missing
`Idempotency-Key` gets `400` `idempotency_key_missing`, and an invalid one
`400` `invalid_idempotency_key`, both with `source.header`.

### Partner scope

Since step 7.6 every ledger operation acts for one partner (D45). The
members, wallets, programs, and transactions routes run the
`partner_scoped` pipeline: `Auth` with `api_keys: true`, which requires
credentials since step 7.9 (D48), then `PartnerScope`, which assigns
`:partner_id`. Since step 11.27 `Auth` assigns `:actor` on every
authenticated route: the user with their email, or the API key with its
name, as `Audit.Actor` types it. Each controller passes the partner as the
first argument of the `Ledger` facade, and the actor to the movements, which
record it (D52), and to every facade function that records its own audit
entry (D74). The webhook events' routes
run it too, since step 8.3. The API key routes, and since step 8.3 the
webhook endpoint's, run `partner_users_scoped`, the same plugs without API
keys.

```mermaid
sequenceDiagram
  participant C as Client
  participant A as Auth
  participant S as PartnerScope
  participant T as Controller
  participant L as LoyaltyEngine.Ledger
  C->>A: request with a session cookie, a personal token, or an API key
  A-->>C: 401 without valid credentials, 403 for a cookie write without X-CSRF-Token
  A->>S: current_user or current_api_key
  S-->>C: 400 an operator without X-Partner-Id, 403 it from anyone else, 404 an unknown partner
  S-->>C: 403 a user who is neither an operator nor a partner's user
  S->>T: partner_id: the key's or the user's partner, or the operator's choice; actor
  T->>L: operation(partner_id, ..., actor)
  L-->>T: only the partner's programs and their accounts
```

- **Who acts.** An API key and a partner user act for their partner. Since
  step 7.17 an operator acts for the partner of the `X-Partner-Id` header,
  and since step 7.22 gets `400` `partner_required` without it, instead of
  acting for the demo partner (D52, D60); anyone else who sends it gets `403`
  `partner_choice_not_allowed`, and an unknown partner `404`
  `partner_not_found`. Since step 11.14 any other user, such as a member or a
  user of no role, acts for no partner and gets `403` `partner_user_required`
  (D72); the demo partner is an ordinary partner. The operator's own views see
  every partner (D49).
- **Who is recorded.** Each new transaction keeps the user or API key that
  recorded it, rendered as its `actor` relationship, and each API key the
  users who created and revoked it, as `createdBy` and `revokedBy` (D52).
  `ManageApiKeys` lets only the partner's own users and operators manage its
  keys; anyone else gets `403` `partner_user_required`.
- **Credentials are required.** Since step 7.9 a request without credentials,
  or with an invalid bearer token or session, answers `401` with
  `WWW-Authenticate: Bearer`, and a write with the session cookie needs its
  `X-CSRF-Token`, so a cookie never acts for its user without it. Only the
  health check, the API reference, and the sign-in endpoints answer without
  credentials.
- **Not found outside the scope.** A currency of another partner's program
  answers `422` `unknown_currency`; its transactions answer `404`; a wallet,
  which is global like its member, shows only the accounts of the partner's
  programs, and its history only their transactions.
- **Responses** of these routes are `no-store`, since they depend on who asks.

### Operator views

Since step 7.10 operators see every partner and member at
`/api/v1/operator/*` (D49), since step 7.13 they onboard a partner with
`POST /api/v1/operator/partners` (D51), and since step 7.18 they summarize
the platform with `GET /api/v1/operator/summary` (D53). The `operator`
pipeline runs `Auth`, without API keys, then `RequireRole`, which answers
`403` `operator_required` to a user who is not an operator; an API key answers
`403` `api_key_not_allowed` and missing credentials `401`. Each controller composes
the facades, which read through ports of their own, separate from the
partner-scoped ones.

| Route | Facades | Document |
| --- | --- | --- |
| `GET /operator/partners`, `/:id` | `Partners`, `Ledger`, `Members` | `partners` with `memberCount`, programs included |
| `POST /operator/partners` | `Partners` | `201` with the new `partners` resource, its program included, and `Location` |
| `GET /operator/members`, `/:id` | `Members`, `Ledger`, `Partners` | `members` with every enrolment, wallets and accounts included; `filter[email]` and `filter[partner]` narrow the list |
| `GET /operator/audit-entries` | `Audit`, `Partners` | `auditEntries`, newest first: `action`, `occurredAt`, `actor` with its `label`, `partner` with its name, and `subject`; `filter[partner]` narrows the list |
| `GET /operator/reconciliation` | `Ledger` | one `reconciliations` resource, id `ledger`: `reconciled` and each discrepancy's `kind`, `subject`, `currency`, `expected`, and `actual` |
| `GET /operator/operators`, `POST`, `DELETE /:id` | `Identity` | `users` with `email`, `status`, `invited` or `active`, `lastSignedInAt`, and `insertedAt`; `201` for an invitation, `204` for a revocation, `409` `operator_self_revocation` (D64) |
| `GET /operator/summary` | `Partners`, `Members`, `Ledger` | one `platformSummaries` resource, id `platform`: `partnerCount`, `memberCount`, and each program's net points with its partner |

```mermaid
sequenceDiagram
  participant C as Operator client
  participant P as Auth and RequireRole
  participant T as Operator.Members.Controller
  participant M as Members
  participant L as Ledger
  participant Pa as Partners
  C->>P: GET /api/v1/operator/members
  P-->>C: 401 without credentials, 403 for an API key or another role
  P->>T: current_user, an operator
  T->>M: list_all_members(page), each with every enrolment
  T->>L: list_wallets_in_every_program(member_ids)
  T->>Pa: list_partners_by_ids(enrolment partner_ids)
  T-->>C: members with enrolments named by partner, wallets and accounts included
```

- **Ports per reader.** `PartnerCatalog`, `MemberCatalog`, and
  `LedgerOverview` serve only these views. `LedgerOverview` is implemented by
  its own `OverviewStore`, and the others next to the partner-scoped ports, so
  a partner's routes cannot reach the unscoped queries (D46, D49, D56).
- **Search by email.** Since step 7.19 `filter[email]` keeps the members whose
  email contains the text, in any case, with `ILIKE` and `%`, `_`, and `\`
  escaped, so they match themselves; the total counts only those members, and
  `Pagination.links/4` keeps the filter in every link. An empty text, another
  filter, or another parameter answers `400` (D54).
- **Filter by partner.** Since step 7.25 `filter[partner]` keeps the members
  of one partner, alone or with `filter[email]`: `Query.page_and_filter/2`
  takes the allowed fields, `BrowseMembers` casts the public id, an id that is
  not a UUID keeping no member, and `MemberStore` narrows the members to those
  with an enrolment of the partner while preloading all their enrolments.
- **Platform summary.** `Partners.count_partners/0` and
  `Members.count_members/0` count with one query each, a member once however
  many partners enrolled them. `Ledger.summarize_platform/0` sums every
  program with the aggregate of a partner's activity, which `LedgerStore`
  shares between `totals_by_program/1` and `platform_totals/0`, and
  `Partners.list_partners_by_ids/1` names each program's partner. A chosen
  partner's activity is `GET /api/v1/activity` with `X-Partner-Id` (D52,
  D53).
- **Onboarding.** `Partners.onboard/3` runs `OnboardPartner`: in one
  transaction it registers the partner, creates its first program through
  `Ledger.create_program/2`, and, given `userEmail`, registers the partner
  user through `Identity.register_user/1`; after the outermost commit it calls
  `Identity.invite_user/2`, which emails a link valid once, 7 days by default. A
  rejected part rolls back the others, and `422` names the attribute, such
  as `taken` at `/data/attributes/currency` (D51).

```mermaid
sequenceDiagram
  participant C as Operator client
  participant T as Operator.Partners.Controller
  participant Pa as Partners
  participant L as Ledger
  participant I as Identity
  C->>T: POST /api/v1/operator/partners
  T->>Pa: onboard(name, programName, currency, userEmail)
  rect rgb(240, 240, 240)
    Pa->>Pa: register the partner
    Pa->>L: create_program(partner, program)
    Pa->>I: register_user(email, partner)
  end
  Pa->>I: invite_user(user, partner name), after the commit
  I-->>I: store the invitation token, email the link
  T-->>C: 201 partners, program included, Location
```

- **Lookups per page.** A page of partners costs one query each for the
  partners, their programs, and their enrolment counts; a page of members one
  for the members with their enrolments, one for their wallets and accounts,
  and one for the partners' names.

### Members' own wallets

Since step 9.2 a signed-in member reads their own balances and movements in
every partner's program (D67), read only. The `member` pipeline runs `Auth`
then `RequireRole`, the plug it shares with the `operator` pipeline since step
9.9, which answers `403` `member_required` to a user without the member role.
`MemberWallets.Controller` takes the user's members from
`Identity.member_ids/1`, so there is no id to guess, reads their wallets and
transactions from `Ledger`, and the partners' names from `Partners`. Its
resources name the partner, program, and currency, and nothing a partner keeps
for itself: not its customer reference or the name it enrolled, its external
references, who recorded a movement, or the other accounts of an entry. Since
step 9.6 `Ledger` returns each movement as a `MemberMovement`, with the sum of
its entries in the members' accounts and its program, so the JSON traverses no
entries, and the balances of every linked member are sorted together by
account.

| Route | Facades | Document |
| --- | --- | --- |
| `GET /me/wallets` | `Identity`, `Ledger`, `Partners` | `memberAccounts`, oldest first: `partnerName`, `programName`, `currency`, and `balance` |
| `GET /me/transactions` | `Identity`, `Ledger`, `Partners` | `memberMovements`, newest first and paginated: `kind`, `amount` for the member, signed, `partnerName`, `programName`, `currency`, `reason` of a reversal, and `insertedAt` |
| `POST /me/emails` | `Identity` | `202` with a message; sends a verification link to the email |
| `POST /email-verifications` | `Identity` | `204`; without a session, the token links the user to the email's member |

Since step 9.4 a member also adds another email, the one a partner enrolled
them with, and verifies it with the emailed link; their user is then linked
to that member too, whose wallets and movements appear in the routes above.
The answer to `POST /me/emails` is the same whether a member has the email
or not, and `Sessions.Throttle` limits it as it does sign-in links. Members,
wallets, and the ledger are never merged.

```mermaid
sequenceDiagram
  participant C as Member client
  participant P as Auth and RequireRole
  participant T as MemberWallets.Controller
  participant I as Identity
  participant L as Ledger
  participant Pa as Partners
  C->>P: GET /api/v1/me/transactions
  P-->>C: 401 without credentials, 403 without the member role
  P->>T: current_user, a member
  T->>I: member_ids(user)
  T->>L: list_member_transactions(member_ids, page)
  L-->>T: MemberMovements, each with its signed amount and program
  T->>Pa: list_partners_by_ids(the programs' partners)
  T-->>C: 200 memberMovements with pagination
```

### Members and Ledger contexts

`LoyaltyEngine.Members` owns members and `LoyaltyEngine.Ledger` owns wallets
and the ledger of their points, following
[D19](DECISIONS.md#d19-split-members-and-wallets-into-the-accounts-and-loyalty-contexts).
The tables and invariants are in [the data model](DATA_MODEL.md).

```text
apps/loyalty_engine/lib/loyalty_engine/
  members.ex                  # facade, scoped by partner_id first (D46):
                              # enrol/3, list_members/2, fetch_member/2,
                              # fetch_member_by_reference/2, rename/2 (D68);
                              # for the operator (D49): list_all_members/1,
                              # fetch_any_member/1,
                              # count_enrolments_by_partners/1,
                              # count_members/0 (D53)
  members/
    member.ex                 # global entity and Ecto schema: the email
    enrolment.ex              # a partner's customer and its rules
    use_cases/
      enrol_member.ex         # opens the transaction, then notifies
      list_members.ex
      fetch_member.ex
      rename_member.ex        # for the imports (D68)
      browse_members.ex       # the operator's views (D49)
    ports/
      member_enroller.ex      # for EnrolMember: link_member/1, enrol/2,
                              # and RenameMember: rename/1
      member_directory.ex     # for the readers, a partner's enrolments:
                              # list_enrolments/2, fetch_enrolment/2,
                              # fetch_enrolment_by_reference/2
      member_catalog.ex       # for BrowseMembers, every member:
                              # list_members/2 with a filter (D54),
                              # fetch_member/1, count_by_partners/1,
                              # count_members/0
      enrolment_notifier.ex   # for EnrolMember, by email
    adapters/ecto/            # MemberStore, implements the store ports
    adapters/swoosh/          # EnrolmentMailer, the notifier
  ledger.ex                   # facade: open_wallet/1, fetch_wallet_id/1,
                              # reconcile/0, and,
                              # scoped by partner_id first (D45),
                              # fetch_wallet/2, list_wallets/3,
                              # list_wallets_by_members/2, earn_points/2,
                              # redeem_points/2, reverse_transaction/2,
                              # fetch_transaction/2, list_transactions/3,
                              # list_partner_transactions/2 (D61),
                              # create_program/2, list_programs/2,
                              # summarize_activity/1;
                              # for the operator (D49):
                              # list_programs_by_partners/1,
                              # list_wallets_in_every_program/1,
                              # summarize_platform/0 (D53)
  ledger/
    wallet.ex                 # entity and Ecto schema
    program.ex, account.ex    # ledger schemas (D24); a program has its
                              # partner and create_changeset (D45)
    transaction.ex, entry.ex  # with record_changeset (D29)
    reversal_reason.ex        # catalog of reversal reasons (D32)
    movement_request.ex       # validated earn or redemption and its
                              # fingerprint (D30, D31)
    reversal_request.ex       # validated reversal and its fingerprint (D32)
    member_movement.ex        # a transaction as its members see it (D67)
    discrepancy.ex            # what the reconciliation reports (D34)
    double_entry.ex           # a movement's and a reversal's entries and
                              # balance changes, pure (D27, D32)
    request_fields.ex         # parse rule, error codes, and fingerprint
    use_cases/                # grouped by capability (D37)
      wallets/
        open_wallet.ex
        fetch_wallet.ex       # by the wallet's public id
        fetch_wallet_id.ex    # only the id, by the member's
        list_wallets.ex       # by the member's public id
        list_wallets_by_members.ex  # of several members, with one query
      movements/
        earn_points.ex
        redeem_points.ex
        reverse_transaction.ex
        notified_movement.ex  # a movement and its notification (D62)
        movement_entry.ex     # a movement's audit entry (D57, D58)
      transactions/
        fetch_transaction.ex
        list_transactions.ex  # history of a wallet, newest first
        list_partner_transactions.ex  # of the partner, newest first (D61)
        list_member_transactions.ex   # of members, as movements (D67)
      programs/
        create_program.ex     # with its system accounts
        list_programs.ex      # of one partner
      activity/
        summarize_activity.ex # the partner's dashboard (D50)
      reconciliation/
        reconcile_ledger.ex
      overview/
        browse_ledger.ex      # the operator's views (D49, D53)
    ports/                    # one per client (D46, D56): wallet_opener,
                              # wallet_directory, points_mover,
                              # transaction_history, program_creator,
                              # program_directory, activity_summarizer, ledger_overview,
                              # ledger_reconciler, movement_notifier,
                              # member_lookup
    adapters/ecto/            # WalletStore: wallet_opener and
                              # wallet_directory; LedgerStore:
                              # points_mover, transaction_history,
                              # activity_summarizer, ledger_reconciler;
                              # ProgramStore: program_creator and
                              # program_directory;
                              # OverviewStore: ledger_overview;
                              # LedgerQueries: their shared queries
  partners.ex                 # facade: register/1, fetch_partner/1,
                              # demo_partner_id/0 (D45, D72); for the operator
                              # (D49): list_partners/1,
                              # list_partners_by_ids/1, onboard/3 (D51),
                              # count_partners/0 (D53)
  partners/
    partner.ex                # entity, Ecto schema, and create_changeset
    use_cases/                # register_partner.ex, fetch_partner.ex,
                              # list_partners.ex, onboard_partner.ex,
                              # invite_user.ex (D59)
    ports/                    # partner_registrar, partner_fetcher,
                              # partner_catalog
    adapters/ecto/            # PartnerStore, implements the three ports
  audit.ex                    # facade: record_with/4, list_entries/2 (D57)
  audit/
    entry.ex                  # entry of the append-only log, Ecto schema
    use_cases/                # record_action.ex, list_entries.ex
    ports/                    # entry_recorder for RecordAction,
                              # entry_catalog for ListEntries
    adapters/ecto/            # EntryStore, implements both ports
  webhooks.ex                 # facade: record_movement/2,
                              # record_import/1 (D68), the
                              # endpoint's fetch, put, and
                              # rotate_secret, and the events'
                              # list, fetch, and redeliver (D62)
  webhooks/
    endpoint.ex               # a partner's endpoint, its secret encrypted
    event.ex                  # the notification of a movement or of the
                              # end of an import, its payload
    attempt.ex                # one delivery attempt, append-only
    payload.ex                # the JSON body of an event
    signature.ex              # Standard Webhooks headers, HMAC-SHA256,
                              # and the partner's verification
    use_cases/                # manage_endpoint.ex, review_events.ex,
                              # record_movement.ex, record_import.ex,
                              # record_event.ex, deliver_event.ex
    ports/                    # endpoint_registrar, event_history,
                              # event_recorder, delivery_log,
                              # webhook_sender, address_resolver
    adapters/ecto/            # EndpointStore: endpoint_registrar;
                              # EventStore: event_history,
                              # event_recorder, and delivery_log
    adapters/req/             # WebhookClient: webhook_sender
    adapters/inet/            # AddressResolver: address_resolver
    adapters/oban/            # DeliveryWorker, the job of one delivery
  imports.ex                  # facade: read_file, accept_file,
                              # list_imports, fetch_import, list_rows, and the limits (D68)
  imports/
    import.ex                 # a partner's file and who uploaded it
    row.ex                    # a line of the file and its outcome
    import_file.ex            # the lines of the file and their order
    import_record.ex          # the fields of a line
    outcome.ex                # what applying a row resulted in
    pipeline.ex               # Broadway pipeline that applies the rows
    pipeline/producer.ex      # reads the pending rows on demand
    pipeline/watchdog.ex      # stops when a stage of the pipeline dies
    pipeline_supervisor.ex    # starts it all again when any of it dies
    use_cases/                # accept_file.ex, apply_row.ex,
                              # apply_customer.ex, apply_operation.ex,
                              # settle_rows.ex, review_imports.ex
    ports/                    # import_recorder, row_queue, import_history,
                              # completion_notifier
    adapters/ecto/            # ImportStore: import_recorder, row_queue,
                              # import_history
  bridges.ex                  # boundary of the bridges between contexts
  bridges/
    import_webhooks.ex        # the imports' completion_notifier, through
                              # Webhooks.record_import/1 (D68)
    movement_webhooks.ex      # the ledger's movement_notifier, through
                              # Webhooks.record_movement/2 (D62)
    ledger_members.ex         # the ledger's member_lookup, through
                              # Members.fetch_any_member/1 (D57)
  infrastructure/encrypted_binary.ex # Ecto type encrypted with
                                     # AES-256-GCM by :crypto (D62)
  infrastructure/page.ex      # validated page of a collection (D18)
  infrastructure/public_id.ex # casts a client's public id (D21)
  infrastructure/outage.ex # waits for an unavailable database (D68)
  infrastructure/transaction.ex # nested transactions, jobs after the
                                # outermost commit (D57)
```

```mermaid
flowchart LR
  Caller[Caller] --> Members[LoyaltyEngine.Members]
  Members --> UseCase[EnrolMember]
  UseCase -->|fetch_partner| Partners[LoyaltyEngine.Partners]
  UseCase -->|enrolment_changeset| Enrolment[Members.Enrolment]
  UseCase -->|transact| Repo
  UseCase -->|link_member email, then enrol| Enroller[Ports.MemberEnroller]
  UseCase -->|open_wallet, for a new member| Ledger[LoyaltyEngine.Ledger]
  UseCase -->|notify, after the commit| Notifier[Ports.EnrolmentNotifier]
  Ledger --> OpenWallet[OpenWallet]
  OpenWallet -->|open| WalletOpener[Ports.WalletOpener]
  Enroller -.->|Ecto MemberStore| Repo[Infrastructure.Repo]
  WalletOpener -.->|Ecto WalletStore| Repo
  Notifier -.->|Swoosh EnrolmentMailer| Mailer[Infrastructure.Mailer]
```

Earning points, since step 6.8, goes through `Ledger.earn_points/2`, and
redeeming them, since step 6.9, through `Ledger.redeem_points/2`, both for a
partner since step 7.6. Each use case
validates the request into a `MovementRequest` with its fingerprint, and one
call to the `PointsMover` port, `earn/3` or `redeem/3`, does the rest in one
database transaction owned by the `LedgerStore` adapter (D27, D28, D30, D31).
An earn moves points from the program's issuance account into the member
account; a redemption, from the member account into the redemption account.
Those entries, and a reversal's opposite ones, with the member balances they
change, come from `Ledger.DoubleEntry`, pure functions of the domain, since
step 8.12; `LedgerStore` finds the accounts, persists the entries, and locks
the balances it changes.

```mermaid
flowchart LR
  Caller[Caller] --> Ledger[LoyaltyEngine.Ledger]
  Ledger --> UseCase[EarnPoints or RedeemPoints]
  UseCase -->|parse| Request[MovementRequest with fingerprint]
  UseCase -->|earn or redeem| Port[Ports.PointsMover]
  Port -.->|Ecto LedgerStore| Tx[one database transaction]
  Tx --> Open[open the member account if missing]
  Open --> Insert[insert the transaction, ON CONFLICT DO NOTHING on the key]
  Insert -->|inserted| Entries[insert the two entries]
  Entries --> Balance[earn: add to the balance; redeem: subtract only where balance >= amount]
  Balance -->|no row updated| Rollback[insufficient_balance, everything rolls back]
  Insert -->|key exists| Replay[same fingerprint: original transaction; otherwise idempotency_key_reused]
```

| `earn_points/4` and `redeem_points/4` result | Meaning |
| --- | --- |
| `{:ok, transaction}` | The movement was recorded, with its audit entry, or had already been recorded under the same key and request; the transaction has its entries |
| `{:error, {:invalid, errors}}` | One error code per invalid field; nothing is read or stored |
| `{:error, :wallet_not_found}` | No wallet has that public id; nothing is stored |
| `{:error, :program_not_found}` | No program of the partner has that currency; nothing is stored |
| `{:error, :idempotency_key_reused}` | The key was already used for another request; nothing is stored |
| `{:error, :insufficient_balance}` | Redemption only: the balance does not cover the amount; nothing is stored, and no account is left open |

Reversing a transaction, since step 6.10, goes through
`Ledger.reverse_transaction/2`, which validates a `ReversalRequest` and calls
`PointsMover.reverse/2` of the same `LedgerStore` (D32). In one
database transaction the adapter checks the reason against the
`reversal_reasons` catalog and loads the original with its entries, rejecting
a reversal. It then inserts the reversal row with `ON CONFLICT DO NOTHING` on
both the key and the reversed transaction, so a retry finds its reversal and a
second reversal is told apart. A new reversal records the original's entries
with opposite signs and changes each member balance in ascending account id:
a credit, or the conditional debit of D27.

| `Ledger.reverse_transaction/2` result | Meaning |
| --- | --- |
| `{:ok, reversal}` | The reversal was recorded, or had already been recorded under the same key and request |
| `{:error, {:invalid, errors}}` | One error code per invalid field; nothing is read or stored |
| `{:error, :transaction_not_found}` | No transaction of the partner's programs has that public id |
| `{:error, :unknown_reason}` | The reason is not in the catalog |
| `{:error, :not_reversible}` | The transaction is itself a reversal |
| `{:error, :already_reversed}` | Another reversal of the transaction exists |
| `{:error, :idempotency_key_reused}` | The key was already used for another request |
| `{:error, :insufficient_balance}` | The reversal of an earn whose points were spent; nothing is stored |

Programs, since step 7.6, belong to a partner (D45). `Ledger.create_program/2`
validates a name and a currency code and calls the `ProgramCreator` port of
`ProgramStore`, which inserts the program and its `issuance` and `redemption`
accounts in one database transaction and answers `currency_taken` for a code
of any partner's program. `Ledger.list_programs/2` pages the partner's
programs through `ProgramDirectory`. The `Partners` context owns the partners:
`Partners.register/1`, `fetch_partner/1`, and `demo_partner_id/0`, the
partner that a migration creates to own the demo program, which no request
acts for by default (D72). Contexts refer to a
partner by its public id, as `Ledger` refers to members (D19), so neither
`Ledger` nor `Identity` depends on `Partners`; `Release.register_partner/2`
creates a partner and its first program in one transaction.

Since step 7.21 the platform keeps an audit log of every action that changes
state (D57), and since step 11.30 the use case that makes each change records
it (D74), whatever calls it: the API, an import, a task, or the console. No
controller records it. `Audit.record_with/4` runs the change in one
transaction and, when it returns `{:ok, result}`, records the action with the
actor, a user or an API key with the user's email or the key's name at that
moment, or a system actor, and the partner, the subject, and the details that
the use case takes from the result. A rejected change records nothing, and a
failed entry rolls the change back. `EntryStore` only inserts: the unique
index on the action, subject, and partner makes a retried request, which
answers its original transaction again, record nothing new, and a statement
trigger rejects every update, delete, or truncate of `audit.entries`.
Operators read it with `GET /api/v1/operator/audit-entries`. Sign-in and
sign-out are not recorded, except a sign-in with a demo link.

Since step 7.23 each entry also keeps its details as they were then, in a
`details` JSON map written with the entry (D58). The use case's `entry`
function returns the subject and the details from the result: a movement's
member, signed amount, currency, program, and reversed transaction; an
enrolment's member and customer reference; a key's or token's name, and a
key's address ranges; an onboarding's partner and program; an endpoint's
URL, and whether it is enabled; a redelivered event's id; and an import's
number of rows. Revoking a personal token deletes it and returns the deleted row,
to keep its name. Since step 11.28 the ledger's `MovementEntry` takes a
movement's details instead of the transactions controller: it reads the
member's email through the ledger's `MemberLookup` port, which
`Bridges.LedgerMembers` implements with `Members.fetch_any_member/1`, since
`Members` depends on `Ledger`. `AuditEntries.JSON` renders the details in
camelCase.

Since step 11.27 a facade function that changes state takes the actor,
`Audit.Actor`, and its use case records the entry itself, through
`Audit.record_with/4`, in the transaction of the change, with the partner,
the subject, and the details it knows (D57). `Members.enrol/4` records
`member_enrolled` and `Members.rename/3` `member_renamed`, with both names,
each time it changes the name, so an enrolment is recorded whatever calls it:
the API with the request's actor, an import with the actor of its upload,
whose label it keeps, or the `seed_members` task as `Actor.seed()`. Since
step 11.28 `Ledger.earn_points/4`, `redeem_points/4`, and
`reverse_transaction/3` record `points_earned`, `points_redeemed`, and
`transaction_reversed` the same way, so a movement is recorded whatever
makes it: the API, or an import, each operation as the actor of its upload.
Since step 11.29 `Identity` records the personal tokens it creates and
revokes, the API keys it creates, limits, revokes, and archives, and the
operators it invites and revokes, and `Partners.onboard/3` and
`invite_user/4` record `partner_onboarded` and `user_invited`, each with the
partner it knows: a token's user's, if any, a key's, the invited user's, the
new partner, and none for an operator. These functions take both the user,
whose role allows the change, and the actor. A system actor,
`{:system, id, name}`, is declared one by one in `Audit.Actor`, with a fixed
id, for the job or task that acts without a user or key: `Release` acts as
`Actor.seed()` when it seeds fake members and as `Actor.release()` when it
onboards a partner from the console, such as the platform's first one, and
a test checks that nothing else does. Since step 11.30
`Webhooks.put_endpoint/3`, `rotate_secret/2`, and `redeliver_event/3` record
`webhook_endpoint_set`, `webhook_secret_rotated`, and
`webhook_event_redelivered` for the endpoint's or the event's partner, each
time, `Imports.accept_file/3` records `import_created` with its number of
rows, and `Identity.sign_in/1` records `signed_in_with_demo_link` as the demo
link's operator: the only change whose actor is the user it signs in, so it
takes no actor. The tests act as
`TestActors.test_actor/0`, a user, or, when the change records its user, as
a movement does, as one that `TestActors.user!/0` inserts.
`ChangesByActorTest` lists the facade functions that change state and fails
when one does not take the actor, and when a module outside the use cases
calls `Audit.record_with/4`.

Each of those use cases has one shape: its `call` runs the whole use case,
its checks and reads too, as the change that `Audit.record_with/4` wraps, and
an `entry/1` takes the entry from the result. Any error rolls the change back
and records nothing, wherever it fails; an `entry/1` that answers
`:unchanged`, as renaming to the same name does, records nothing either. The
log records changes, not attempts (D74).

```mermaid
sequenceDiagram
  participant E as Entry point: controller, import, task, or console
  participant M as Members facade
  participant U as EnrolMember
  participant L as Audit, Transaction, EntryStore
  E->>M: enrol(partner_id, attrs, actor)
  M->>U: call(partner_id, attrs, actor)
  U->>L: record_with(:member_enrolled, actor, change, entry_of)
  L->>L: BEGIN
  L->>U: change: find the partner, check, link the member, open the wallet, enrol
  U-->>L: {:ok, enrolment}
  L->>L: INSERT entry ... ON CONFLICT DO NOTHING
  L->>L: COMMIT, then the enrolment notice
  L-->>E: {:ok, enrolment}
```

The transaction may wrap others: `Infrastructure.Transaction.run/1` joins the
transaction already open, and `after_commit/1` defers a job until the
outermost one commits, or discards it on a rollback. Enrolling, onboarding,
and inviting a colleague defer their emails this way, so a customer's notice
or a user's invitation never goes out for a change that the audit log's
transaction rolls back.

| Action | Recorded by | Subject |
| --- | --- | --- |
| `member_enrolled` | `Members.enrol/4`, since step 11.27, from `POST /members`, an import, or a task | the member |
| `member_renamed` | `Members.rename/3`, since step 11.27, from an import | a new id per renaming, with the member, the customer reference, and both names in the details |
| `points_earned`, `points_redeemed` | `Ledger.earn_points/4`, `redeem_points/4`, since step 11.28, from `POST /wallets/:id/earn`, `/redeem`, or an import | the transaction |
| `transaction_reversed` | `Ledger.reverse_transaction/3`, since step 11.28, from `POST /transactions/:id/reversal` | the reversal |
| `partner_onboarded` | `Partners.onboard/3`, since step 11.29, from `POST /operator/partners` or `Release.register_partner/2` | the new partner |
| `api_key_created`, `api_key_allowed_ips_set`, `api_key_revoked`, `api_key_archived` | `Identity.create_api_key/4`, `set_api_key_allowed_ips/5`, `revoke_api_key/4`, `archive_api_key/4`, since step 11.29, from `POST /api-keys`, `PATCH /api-keys/:id`, `DELETE /api-keys/:id`, `POST /api-keys/:id/archival` | the API key |
| `personal_token_created`, `personal_token_revoked` | `Identity.create_personal_token/3`, `revoke_personal_token/3`, since step 11.29, from `POST /me/tokens`, `DELETE /me/tokens/:id` | the personal token |
| `user_invited` | `Partners.invite_user/4`, since step 11.29, from `POST /users` | the invited user |
| `operator_invited`, `operator_revoked` | `Identity.invite_operator/3`, `revoke_operator/3`, since step 11.29, from `POST /operator/operators`, `DELETE /operator/operators/:id` | a new id per change, with the user's id and email in the details (D64) |
| `signed_in_with_demo_link` | `Identity.sign_in/1`, since step 11.30, from `POST /sessions` with a demo link's token | a new id per sign-in, with the operator's email in the details (D65) |
| `webhook_endpoint_set`, `webhook_secret_rotated` | `Webhooks.put_endpoint/3`, `rotate_secret/2`, since step 11.30, from `PUT /webhook-endpoint`, `POST /webhook-endpoint/secret-rotation` | a new id per change |
| `webhook_event_redelivered` | `Webhooks.redeliver_event/3`, since step 11.30, from `POST /webhook-events/:id/redelivery` | a new id per redelivery |
| `import_created` | `Imports.accept_file/3`, since step 11.30, from `POST /imports` | the import |

Reconciling the ledger, since step 6.12, goes through `Ledger.reconcile/0` and
the `LedgerReconciler` port of `LedgerStore` (D34). Two read-only queries find
the transactions whose entries do not sum to zero per currency and the member
accounts whose stored balance differs from the sum of their entries. The
result is `{:ok, discrepancies}`, with one `Ledger.Discrepancy` each, or
`{:ok, []}`; nothing is ever corrected. Since step 7.20 an operator also runs
it with `GET /api/v1/operator/reconciliation` (D55).

```mermaid
flowchart LR
  Operator[operator, remote console] --> Reconcile[Ledger.reconcile/0]
  Api[operator, GET /operator/reconciliation] --> Reconcile
  Reconcile --> Store[LedgerStore.reconcile/0]
  Store --> Q1[entries per transaction and currency, sum != 0]
  Store --> Q2[member balance != sum of its entries]
  Q1 & Q2 --> Result[list of discrepancies]
```

Since step 7.7 a partner enrols its customers (D46). `Members.enrol/3` links
the global member whose email matches, without regard to case, or creates it
with its wallet, and stores the enrolment, all in one transaction. After the
outermost commit (D57) the customer gets a notice by email naming the partner, unless
`notify: false`, as the seed of fake members passes; a failed notice is only
logged.

| `Members.enrol/3` result | Meaning |
| --- | --- |
| `{:ok, enrolment}` | The enrolment, with its member, was stored; a new member also got a wallet, with no accounts |
| `{:error, {:invalid, errors}}` | One error code per invalid field; no transaction starts |
| `{:error, :customer_reference_taken}` | The partner already uses the reference; nothing is stored |
| `{:error, :already_enrolled}` | The partner already enrolled the member with that email; nothing is stored |
| `{:error, :partner_not_found}` | No partner has that public id; nothing is stored |
| `{:error, :wallet_exists}` | The new member already has a wallet; nothing is stored |

Reading goes through the same facades, and each answers for its own entities:
`Members` for a partner's enrolments and `Ledger` for wallets. Because a
wallet stores the public id of its member, `Ledger` lists a member's wallets
and fetches a wallet without asking `Members`; the API checks the enrolment
first for `GET /api/v1/members/:id/wallets`. A wallet fetched by its id, and
the movements on it, stay global like the member, showing only the partner's
accounts (D45, D46). Enrolling a new member always opens a wallet, so the API
answers `404` for a member whose wallet total is `0`.

```mermaid
flowchart LR
  Caller[Caller] --> Members[LoyaltyEngine.Members]
  Members --> List[ListMembers] -->|list partner_id, page| Directory[Ports.MemberDirectory]
  Members --> Fetch[FetchMember] -->|fetch partner_id, public_id| Directory
  Caller --> Ledger[LoyaltyEngine.Ledger]
  Ledger --> LW[ListWallets] -->|list_wallets_by_member| WDirectory[Ports.WalletDirectory]
  Ledger --> LWM[ListWalletsByMembers] -->|list_wallets_by_members| WDirectory
  Ledger --> FW[FetchWallet] -->|fetch public_id| WDirectory
  Ledger --> FWI[FetchWalletId] -->|fetch_id member_public_id| WDirectory
```

| Operation | Result |
| --- | --- |
| `Members.list_members(partner_id, %{number: n, size: s})` | `{:ok, %{entries: enrolments, total: total, page: page}}`, each with its member, or `{:error, :invalid_page}` |
| `Members.fetch_member(partner_id, member_public_id)` | `{:ok, enrolment}`, or `{:error, :not_found}` for a member the partner did not enrol |
| `Ledger.list_wallets(member_public_id, page)` | `{:ok, %{entries: wallets, total: total, page: page, member_id: id}}`, `{:error, :invalid_page}`, or `{:error, :not_found}` for an id that is not a UUID; an unknown member has no wallets |
| `Ledger.fetch_wallet(public_id)` | `{:ok, wallet}`, or `{:error, :not_found}` |
| `Ledger.fetch_wallet_id(member_public_id)` | `{:ok, wallet_public_id}`, without loading its accounts, or `{:error, :not_found}` |
| `Ledger.list_wallets_by_members(member_public_ids)` | `%{member_public_id => [wallet]}`, with `[]` for a member without wallets |

- `Infrastructure.Page.new/1` validates the page: `number` from 1, `size` from
  1 to `PAGE_MAX_SIZE`, and the first page of `PAGE_DEFAULT_SIZE` members by
  default, `100` and `20` when unset. Members are listed by
  internal id, the order of insertion, and `total` counts every member (D18).
- An id that is not a UUID is not found without a database lookup:
  `Infrastructure.PublicId.cast/1` returns `{:error, :not_found}` for it, and
  the three use cases that take a public id use it.
- `Ledger.Wallet.member_id()` is the type of the public id of the member who
  owns a wallet, shared by every `Ledger` port.

- The `LoyaltyEngine.Members` and `LoyaltyEngine.Ledger` configurations
  select one adapter per port, such as `member_directory` or `points_mover`.
  Today the Members store ports point to `MemberStore`, its notifier to
  `EnrolmentMailer`, the wallet ports to `WalletStore`, the program ports to
  `ProgramStore`, `LedgerOverview` to `OverviewStore`, and the other Ledger
  ports to `LedgerStore`. In tests each port is its own Mox double, such as
  `MemberEnrollerMock` or `PointsMoverMock` (D38).
- A port serves one client: it groups the operations that client needs and
  that change together, such as `MemberEnroller` for enrolling and
  `MemberDirectory` for reading a partner's members (D46). It is split when
  the adapter's technology differs, as `EnrolmentNotifier` sends email, or
  when writes and reads have different clients. A port with one operation is
  named after it, such as `WalletOpener` or `DatabaseChecker`. The Ledger
  ports still follow one operation each until step 7.15 groups them. A
  configuration key is the port's name in snake case, such as
  `member_directory` or `database_checker`, so a port can move to another
  adapter in the configuration alone.
  A read that returns `{:ok, value}` or `{:error, :not_found}` is a `fetch`, as
  in Elixir's `Map.fetch/2`; `find` and `get` are not used. An
  adapter is named after what it is, such as the `MemberStore` that persists
  members or the `DatabaseProbe` that queries the database, so one adapter can
  implement several ports of its context.
- Each context keeps its entities, with their changesets, at its root, its use
  cases in `use_cases/`, its ports in `ports/`, and its adapters in
  `adapters/`. A context with several capabilities groups its use cases and
  ports in one subfolder per capability, with the same name in both layers and
  in the module names, as `Ledger.UseCases.Movements.EarnPoints` (D37). Every
  operation of a context is a use case, and the facade
  delegates to it with `defdelegate`.
- `Members.Member` and `Ledger.Wallet` are the entities and their Ecto
  schemas (D20). Since step 6.7, `Ledger` also has the `Program`, `Account`,
  `Transaction`, and `Entry` schemas of its double-entry ledger (D24), used by
  the earn of step 6.8. `Transaction.record_changeset/1` checks a transaction
  with its entries, including that they sum to zero per currency, and the
  database enforces the same invariants with constraints and triggers. Use
  cases may open a transaction with `Infrastructure.Repo.transact/1`, but they
  read and write tables only through their ports.
- Contexts refer to each other's entities by public id: a wallet stores the
  public id of its member, and the internal `id` of a member never leaves
  `Members` (D19).

### Identity and sign-in

Step 7.5 implements the sign-in of
[D42](DECISIONS.md#d42-sign-people-in-with-magic-links-and-partner-systems-with-api-keys),
with the choices of
[D44](DECISIONS.md#d44-implement-sign-in-in-an-identity-context). Since step
7.9 every other endpoint, except the health check and the API reference,
requires these credentials or an API key (D48).

| Method and path | Operation | Credentials | Success |
| --- | --- | --- | --- |
| `POST /api/v1/sign-in-links` | `requestSignInLink` | None | `202`, the same for any email |
| `POST /api/v1/sessions` | `signIn` | The link's token in the body | `201`, the user, a CSRF token, and the `le_session` cookie |
| `DELETE /api/v1/sessions/current` | `signOut` | Cookie and `X-CSRF-Token` | `204`, the session and cookie deleted |
| `GET /api/v1/me` | `fetchCurrentUser` | Cookie or bearer token | `200`, the user and roles, and a CSRF token with the cookie |
| `GET /api/v1/me/tokens` | `listPersonalTokens` | Cookie or bearer token | `200`, without secrets, expired ones included, with their `expiresAt` |
| `POST /api/v1/me/tokens` | `createPersonalToken` | Cookie and `X-CSRF-Token`, or bearer token | `201`, the secret shown once, with `expiresAt`: after `expiresInDays`, from 1 to 30 by default, or 24 hours by default; `422` `out_of_range` for another validity |
| `DELETE /api/v1/me/tokens/:id` | `revokePersonalToken` | Cookie and `X-CSRF-Token`, or bearer token | `204`, or `404` for a token of someone else |
| `GET /api/v1/api-keys` | `listApiKeys` | A partner user's cookie or personal token | `200`, the partner's keys, revoked ones included and archived ones not, without secrets |
| `POST /api/v1/api-keys` | `createApiKey` | A partner user's cookie and `X-CSRF-Token`, or personal token | `201`, the secret `le_live_<id>_<secret>` shown once |
| `PATCH /api/v1/api-keys/:id` | `updateApiKey` | A partner user's cookie and `X-CSRF-Token`, or personal token | `200`, the key with its new `allowedIps`; `409` `api_key_revoked` for a revoked key, `422` for an invalid range |
| `DELETE /api/v1/api-keys/:id` | `revokeApiKey` | A partner user's cookie and `X-CSRF-Token`, or personal token | `200`, the key with `revokedAt`, or `404` for a key of another partner |
| `POST /api/v1/api-keys/:id/archival` | `archiveApiKey` | A partner user's cookie and `X-CSRF-Token`, or personal token | `204`, a revoked key deleted for good, archived; `409` `api_key_active` for a key not yet revoked, `404` for an archived key or another partner's |
| `GET /api/v1/users` | `listPartnerUsers` | A partner user's cookie or personal token | `200`, the partner's users, oldest first |
| `POST /api/v1/users` | `inviteUser` | A partner user's cookie and `X-CSRF-Token`, or personal token | `201`, the invited user of the partner, emailed a link to sign in |

Since step 7.8 a partner's systems send its API keys (D47). A key is a bearer
token recognized by its `le_live_` prefix: on the partner's routes, the
`partner_scoped` pipeline runs `Auth` with `api_keys: true`, which finds the
active key by its lookup id, compares the hash of the secret in constant
time, checks the client's address against the key's ranges, if it has any,
records its use, and assigns `:current_api_key`; `PartnerScope` then
acts for the key's partner. On the user's routes, a key answers `403`
`api_key_not_allowed`, so keys never manage keys or users nor reach the
operator's views (D49). A user of no
partner answers `403` `partner_user_required` on the key routes, and a
revoked or unknown key `401`.

Since step 11.3 a key may be limited to address ranges, `allowedIps`, set
when it is created or replaced with `PATCH /api/v1/api-keys/:id`: from any
other address it answers `403` `api_key_address_not_allowed`, without
recording a use. `ClientAddress` gives the client's address, the request's
peer or, behind a proxy, the header `CLIENT_IP_HEADER` names, `fly-client-ip`
in production, as the throttle
of sign-in links counts it.

Since step 7.14 a partner user invites a colleague with `POST /api/v1/users`
(D59), on the same `partner_users_scoped` routes as the keys, so an API key
answers `403` `api_key_not_allowed`. `Partners.invite_user/4` checks that the
inviter is a user of the partner, or an operator acting for it (D52), or
answers `:not_allowed`, which the API renders as `403`
`partner_user_required`; in one transaction it registers the colleague as a
user of the partner through `Identity.register_user/1`, and
`Transaction.after_commit/1` emails the invitation through
`Identity.invite_user/2`, as onboarding does. Since step 11.29 the use case
records `user_invited` with the invited user's email as its details, and a
taken or invalid email answers `422` on `/data/attributes/email`.

Since step 7.24 `GET /api/v1/users` lists the partner's users, oldest first,
to the same callers: `Identity.list_partner_users/2` applies the same rule
and reads them through the `UserDirectory` port, which `UserStore`
implements. The users are `users` resources with their email and roles,
without a link, since a partner's user has no endpoint of their own.

Since step 8.20 operators manage the operators at `/api/v1/operator/operators`
(D64). `Identity.ManageOperators` lets only an operator list, invite, and
revoke them, through the `OperatorRoster` port, which `UserStore` implements.
Inviting registers the operator, or gives the role back to a user of no role,
and emails the invitation after the commit through `InviteUser.operator/1`;
revoking locks the revoker and the revoked in a fixed order, checks that the
revoker is still an operator and not the one revoked, then clears the flag
and deletes every token of the user. A session start sets
`users.last_signed_in_at`, which makes an operator `active` instead of
`invited`.

```mermaid
sequenceDiagram
  participant Op as Operator
  participant API as Operators controller
  participant Id as Identity.ManageOperators
  participant Store as UserStore
  Op->>API: DELETE /operator/operators/:id
  API->>Id: revoke_operator(current_user, id, actor)
  Id->>Store: lock_operators([revoker, revoked]) FOR UPDATE
  alt revoker no longer an operator
    Id-->>API: not_allowed, 403
  else revoked is the revoker
    Id-->>API: self, 409
  else
    Id->>Store: revoke_operator: operator false, delete tokens
    Id->>Id: record operator_revoked in the same transaction
    API-->>Op: 204
  end
```

Since step 8.21 the release console makes an operator a permanent demo link
(D65): `Release.create_demo_link/1` calls `Identity.create_demo_link/1`, which
registers the operator, or gives the role to a user of no role, stores the
hash of a new `demo_link` token in place of theirs through the
`DemoLinkManager` port, which `TokenStore` implements, and returns its URL, an
emailed link's with the token in its fragment, so the web client's sign-in
page uses it unchanged. `SignIn` tries the token as a sign-in link, then as
an invitation, then, while `demo_links_enabled` is on, as an operator's demo
link, which it does not use up, and says which it was in `via`. Since step
11.30 it records `signed_in_with_demo_link` for the last itself, as the
operator, in the transaction of the new session. Revoking the
operator deletes the link with their other tokens.

```mermaid
sequenceDiagram
  participant App as Web client on app.
  participant API as API on api.
  participant Mail as Mailer: Resend or local mailbox
  participant User as User's inbox
  App->>API: POST /sign-in-links {email}
  API->>API: Throttle: by default 20 per hour per address, 5 per email
  API->>Mail: link to SIGN_IN_URL#token=secret, when the user or member exists
  API-->>App: 202, the same answer for any email
  Mail->>User: email with the link
  User->>App: opens /sign-in#token=secret
  App->>API: POST /sessions {token}
  API->>API: redeem the link token once, link the member, store a session hash
  API-->>App: 201 user and csrfToken, Set-Cookie le_session
  App->>API: DELETE /sessions/current, cookie and X-CSRF-Token
  API-->>App: 204, cookie deleted
```

- **Domain.** `LoyaltyEngine.Identity` owns `User`, with its email, unique
  without regard to case, and its `operator` flag, and `UserToken`, which
  stores the SHA-256 hash of each secret with its context: a sign-in link,
  valid once; an invitation, valid once (D51); a session; or a named
  personal token, valid until its `expires_at` or until revoked. The first
  three last 15 minutes, 7 days, and 60 days, and a personal token 24 hours,
  or the days its user asks for, at most 30, unless configured otherwise
  (D70, step 11.4). Its ports serve one
  client each (D46, D56): `UserRegistrar` for `RegisterUser`, implemented by
  `Adapters.Ecto.UserStore`; `SignInLinkIssuer` for `RequestSignInLink`,
  `InvitationIssuer` for `InviteUser`, `SessionStarter` for `SignIn`,
  `TokenVerifier` for `Authenticate`, and `PersonalTokenManager` for
  `ManagePersonalTokens`, all implemented by `Adapters.Ecto.TokenStore` over
  `users_tokens`; and `SignInLinkSender`, implemented by
  `Adapters.Swoosh.SignInMailer`. Since step 7.8 it owns the
  partners' `ApiKey`s too, with one port per client (D46, D47):
  `ApiKeyManager` for `ManageApiKeys` and `ApiKeyVerifier` for
  `AuthenticateApiKey`, both implemented by `Adapters.Ecto.ApiKeyStore`.
- **Roles.** `Identity.roles/1` returns `operator` for an operator,
  `partner_user` for a user linked to a partner by `partner_id`, and, since
  step 9.3, `member` for a user linked to a member, all that apply.
  `Identity.member_ids/1` gives the members' public ids. Every user the
  stores return has their links loaded.
- **Members' sign-in.** Since step 9.3 (D67), `RequestSignInLink` asks the
  `MemberLookup` port for the member of an email that has no user; the
  bridge `Bridges.MemberIdentities` implements it with
  `Members.fetch_member_by_email/1`, since `Members` depends on `Identity`
  through `Partners`. A member gets a user of no role, with the member's
  email, and the link. Since step 9.5 `SignIn` and `VerifyEmail` share
  `LinkMember`, which they call within their own transaction: it asks the
  same port for the member of the email and, unless the user's loaded links
  already hold it, links them in `user_members` through the `MemberLinker`
  port, implemented by `Adapters.Ecto.TokenStore`. A user of any role so
  gains the member role, and a repeat sign-in writes no link.
- **Members' other emails.** Since step 9.4 (D67), `AddEmail` stores a token
  of context `email_verification`, with the email, through the
  `EmailVerifier` port, implemented by `Adapters.Ecto.TokenStore`, and sends
  its link, the web client's `verify-email` page beside `sign-in`, with
  `SignInLinkSender.deliver_email_verification/2`. `VerifyEmail` redeems the
  token once within its validity, 15 minutes by default, and, in the same
  transaction, links the user to the member of that email, if any, with
  `LinkMember`. A member may be linked to several users, one per user who
  verified its email; members are never merged. Since step 9.7 storing a
  token first deletes every expired verification token, so the email of an
  unopened link is not kept. Since step 9.8 `User` validates the email by
  the same rules as a registration's.
- **Users.** Nobody signs up: `mix loyalty_engine.create_user EMAIL
  [--operator] [--partner PARTNER_ID]` creates a user, and a release runs
  `LoyaltyEngine.Release.create_user/2`. `mix loyalty_engine.create_partner
  NAME --currency CODE [--user EMAIL]` creates the partner first, with its
  first program and partner user. An operator onboards one from the API too,
  which invites the user by email (D51).
- **`LoyaltyEngineApi.Auth`.** The plug of the `authenticated` pipeline reads
  `Authorization: Bearer` first and the cookie otherwise, and answers `401`
  with `WWW-Authenticate: Bearer` when neither authenticates; an invalid
  bearer token never falls back to the cookie. With the cookie, a `POST` or
  `DELETE` needs `X-CSRF-Token`, an HMAC of the session token with the
  endpoint's secret, or answers `403`. Its responses are `no-store`.
- **Cookie.** `le_session` is `HttpOnly`, `Secure`, `SameSite=Lax`, for the
  API's host, and lasts as long as its session.
- **Rate limit.** `Sessions.Throttle` counts requests for links in windows
  of `RateLimit`, one hour by default, by client address and by email, and
  builds the `429` with `Retry-After` that both routes answer. The address
  comes from the header `CLIENT_IP_HEADER` names, `Fly-Client-IP` on Fly.io.
  It counts in ETS, so its limits hold per machine (D47).
- **Email.** Swoosh sends a plain-text email through `Infrastructure.Mailer`,
  shared with the enrolment notices (D46), from "Loyalty Engine" at
  `MAIL_FROM`: to the local mailbox in development, at `/dev/mailbox`, which
  `mix requests` reads to sign in, to the test adapter in the tests, and
  through Resend in production. A failed delivery is logged, and the answer
  stays `202`.

### Webhooks

Since step 8.2 every movement notifies its partner's webhook endpoint (D62).
The movement use cases, `EarnPoints`, `RedeemPoints`, and
`ReverseTransaction`, run the `PointsMover` call through
`NotifiedMovement.run/3`: in one `Infrastructure.Transaction`, it moves the
points and, when the movement succeeds, calls the ledger's `MovementNotifier`
port with the partner and the transaction. A rejected movement notifies
nothing, and a notification that fails rolls the movement back.

`Bridges.MovementWebhooks` implements the port by calling the facade
`Webhooks.record_movement/2`, which runs `RecordMovement`. It lives outside
both contexts, so neither knows the other, and it enters `Webhooks` only
through its facade. Every partner has an endpoint from its registration,
since step 8.7: one whose endpoint is disabled records nothing, and a
partner without one raises, rolling the movement back rather than losing its
event. Otherwise it builds the event: an `evt_…` public id, the type of the
movement's kind, `transaction.earned`, `transaction.redeemed`, or
`transaction.reversed`, and the JSON payload, built once with
`Webhooks.Payload` from the transaction and the member as the partner
enrolled them, read through `Members.list_members_by_ids/2`. `EventStore`
inserts the event and its Oban job in the movement's transaction: the jobs
table is the outbox, so a committed movement always has its delivery queued
and a rolled-back one has neither. The unique index on the event's
transaction makes a retried request, which returns its stored transaction,
insert nothing and enqueue nothing.

Since step 10.6 the end of an import notifies too, with `import.completed`, and
its operations do not (D68). `Bridges.ImportWebhooks` implements the imports'
`CompletionNotifier` port with `Webhooks.record_import/1`, whose payload has the
import's totals. Both use cases record through `RecordEvent`, which asks for the
endpoint. An event refers to its transaction or to its import, and a unique
index on each keeps one event of either.

```mermaid
sequenceDiagram
  participant U as EarnPoints
  participant M as NotifiedMovement
  participant S as LedgerStore
  participant W as Bridges.MovementWebhooks, Webhooks facade, RecordMovement
  participant E as EventStore
  participant DB as PostgreSQL
  U->>M: run(partner_id, move)
  M->>DB: BEGIN
  M->>S: earn(partner_id, request)
  S-->>M: {:ok, transaction}
  M->>W: notify(partner_id, transaction)
  W->>E: enabled_endpoint?(partner_id)
  W->>E: insert_event(event with payload)
  E->>DB: INSERT webhooks.events ON CONFLICT (transaction_id) DO NOTHING
  E->>DB: INSERT oban.oban_jobs, only for a new event
  M->>DB: COMMIT
```

Oban runs `DeliveryWorker` in the `webhooks` queue. Each attempt runs
`DeliverEvent`: it reads the event and its partner's endpoint through the
`DeliveryLog` port, signs the stored payload with the endpoint's secret and the
current time as Standard Webhooks defines (`webhook-id`, `webhook-timestamp`,
and `webhook-signature`, `v1,` and the Base64 HMAC-SHA256 of
`id.timestamp.body`), and posts it through the `WebhookSender` port,
`WebhookClient` with Req, which waits 10 seconds, follows no redirect, does not
retry, and keeps only the answer's status, reading no further than the body's
first chunk (step 11.19). Since step 11.16 it first asks `Destination` where to
connect: the host's addresses, through the `AddressResolver` port, must all be
public as `PublicAddress` judges them, or the attempt fails without connecting,
with a neutral error. The client connects to the checked address itself and
gives Mint the URL's host for the `Host` header, SNI, and the certificate's
check, so a name that resolves elsewhere in between changes nothing. Setting the
endpoint refuses such a host as well. Only a `2xx` answer delivers the event.
Every attempt is recorded in `webhooks.attempts` with the next number, the URL,
the duration, and the status or the error, and the event's status changes with
it, under a lock on the event, where its status is read too: a `delivered` event
stays delivered, since an attempt that overlapped the one that delivered it may
end after it (step 8.9). A failed attempt returns an error, so Oban retries it
after 5 seconds, 5 minutes, 30 minutes, 2 hours, 5 hours, and 10 hours twice, 8
attempts in all; the last one marks the event `failed`. A delivered event is not
posted again, and a job whose event no longer exists is cancelled.

Since step 8.4 `Webhooks.Signature.verify/4` checks a delivery as its
partner does, so the tests verify what was sent, and the demo receiver of
step 8.5 can check what it receives: the headers must hold the id, a
timestamp within 5 minutes of the clock, and a `v1` signature of the body
with the secret, among the space-separated signatures of the header,
compared in constant time with `:crypto.hash_equals/2`. A changed body or
id, another secret, or an old timestamp fails.

Since step 8.5 a demo receiver stands in for a partner's server, so the demo
shows the webhooks arriving without one, and every partner's endpoint points
at it until the partner sets its own URL. Each partner gets its endpoint
there, enabled, with a secret, when it is registered, since step 8.7, so it
needs no setup. `demoReceiver: true` in `PUT /api/v1/webhook-endpoint` points
it back there, which the web client's switch uses, and the resource tells
whether it does. Since step 8.25, `demoFailureRate`, from 0 to 100, makes it
fail that percentage of the deliveries at random, so the retries can be tried
by hand (D66): the use case writes it into the demo receiver's URL as
`?fail=503&rate=30`, and reads it back from there as the resource's
`demoFailureRate`, 0 for a partner's own URL. Its URL is the
`demo_receiver_url` configured by `config/runtime.exs`: `https://` and
`PHX_HOST` in production, and `http://localhost` and the `PORT` elsewhere,
whose plain http the endpoint accepts only where `allow_local_http` is set,
outside production.

The receiver is `LoyaltyEngineApi.DemoReceiver`, a plug of the endpoint ahead
of `JsonApi.ContentType` and the body parser, since it takes plain JSON and
needs the body's exact bytes. It is not part of the API's description. What
it received is read through the API instead, since step 8.8: its payloads
name the partner's members, so only the partner reads them.

| Method and path | Answer |
| --- | --- |
| `POST /api/demo/webhook-receiver/:partner_id` | `204` when the signature verifies with the partner's secret, through `Webhooks.verify_delivery/4`, `401` when it does not, which it does not keep since step 11.17, `404` for an unknown partner, and `413` for a body over 1 MB or `400` for one it cannot read, neither kept; `?fail=503` answers that status instead, `&times=2` only to the first 2 arrivals of each event, and `&rate=30` only to 30% of the arrivals, drawn at random |
| `GET /api/v1/demo-receiver/deliveries` | `listDemoDeliveries`, for the partner's users, API keys, and operators acting for it: `200`, the partner's last 50 deliveries, newest first, as `demoDeliveries` resources with `webhookId`, `eventType`, `verified`, always true since step 11.17, `answeredWith`, `receivedAt`, and `payload`; `401` without credentials |

`DemoReceiver.Inbox`, a GenServer of the API's supervisor, keeps the
partner's last 50 deliveries and counts an event's arrivals only while a
failure is chosen with `times`, so its memory stays bounded (step 8.10). It
lives in memory: a restart empties it, while the events and attempts stay in
the database.

```mermaid
flowchart LR
  Oban[Oban, queue webhooks] --> Worker[DeliveryWorker.perform]
  Worker --> Deliver[DeliverEvent]
  Deliver -->|fetch_delivery| Log[Ports.DeliveryLog]
  Deliver -->|headers| Signature[Webhooks.Signature]
  Deliver -->|resolve the host| Destination[Webhooks.Destination]
  Destination -->|resolve| Resolver[Ports.AddressResolver]
  Destination -->|public?| Public[Webhooks.PublicAddress]
  Resolver -.->|Inet AddressResolver| DNS[system resolver]
  Deliver -->|post to the checked address| Sender[Ports.WebhookSender]
  Deliver -->|record_attempt| Log
  Log -.->|Ecto EventStore| DB[(webhooks.events, webhooks.attempts)]
  Sender -.->|Req WebhookClient| Partner[partner's https endpoint]
  Deliver -->|2xx: :ok, else {:error, reason}| Worker
  Worker -->|retry as DeliveryPolicy says, up to 8 attempts| Oban
```

Since step 11.12 `Webhooks.DeliveryPolicy` holds the attempts, the wait
after each failed one, the answer's time limit, and the signature's
tolerance, which `DeliveryWorker`, `WebhookClient`, and `Signature` apply and
`GET /api/v1/settings` publishes (D71).

`Webhooks.put_endpoint/3` creates a partner's `https` endpoint, enabled unless
it says otherwise, with a new `whsec_` secret of 32 random bytes, and returns
the secret once; on an endpoint that exists it changes the URL and whether it is
enabled and keeps the secret. `Webhooks.rotate_secret/2` replaces the secret and
returns the new one once. `EndpointStore` keeps one endpoint per partner, the
secret encrypted through the `EncryptedBinary` Ecto type: AES-256-GCM with OTP's
`:crypto`, a fresh 12-byte IV per value, and its authentication tag, stored as a
version byte, the IV, the tag, and the ciphertext. A value altered in the
database, or encrypted under another key, fails to load instead of returning
other bytes.

Since step 8.3 the API manages them (D62):

| Method and path | Operation | Credentials | Success |
| --- | --- | --- | --- |
| `GET /api/v1/webhook-endpoint` | `getWebhookEndpoint` | A partner user's or operator's cookie or personal token | `200`, its URL, whether it is enabled, `demoReceiver`, and `demoFailureRate`, without the secret |
| `PUT /api/v1/webhook-endpoint` | `putWebhookEndpoint` | The same, with `X-CSRF-Token` for a cookie | `200`, the updated endpoint, which keeps its secret; `422` for a `demoFailureRate` that is not an integer from 0 to 100 |
| `POST /api/v1/webhook-endpoint/secret-rotation` | `rotateWebhookSecret` | The same | `200`, the new secret shown once |
| `GET /api/v1/webhook-events` | `listWebhookEvents` | The partner's API key too | `200`, a page of events, newest first |
| `GET /api/v1/webhook-events/:id` | `getWebhookEvent` | The partner's API key too | `200`, the event, its payload, and its attempts in order |
| `POST /api/v1/webhook-events/:id/redelivery` | `redeliverWebhookEvent` | The partner's API key too | `202`, the event `pending` again, or `409` `not_failed` |

The endpoint's routes run `partner_users_scoped`, so an API key gets `403`
`api_key_not_allowed`: a key that leaked must not send the partner's events to
another URL. The controller then asks `Identity.manages_partner?/2`, as the API
keys' use case does, so a user of no partner gets `403` `partner_user_required`.
The events' routes run `partner_scoped`, so a partner's systems list them, see
why a delivery failed, and redeliver it. Each event has the `transactionId` or
the `importId` of what it notifies, and the other is null. The resource
`webhookEndpoints` has the partner's id, since a partner has one, and
`webhookEvents` the event's `evt_…` id, with its type as `eventType`, since
JSON:API reserves `type`. Another partner's event answers `404`. A redelivery
sets the failed event back to `pending` and inserts its new Oban job in one
transaction, after locking the event, so two requests enqueue one job. Each
change records its action in the audit log each time, with the subject `{type,
:each_time}`, whose id `Audit` makes since step 8.16: a partner changes its one
endpoint, and may redeliver an event, more than once, and the log records an
action once per subject.

### Imports

Since step 10.2 a partner uploads a file of its customers and operations with
`POST /api/v1/imports`, as
[D68](DECISIONS.md#d68-import-a-partners-file-with-one-broadway-pipeline-over-postgresql)
decides: an API key, a user of the partner, or an operator acting for it.
[The imports walkthrough](IMPORTS_WALKTHROUGH.md) follows a file through it. The
body is the file, in JSON Lines. The file is stored as an import with a pending
row per line. A pipeline applies its customers, since step 10.3, and then its
operations, since step 10.4, and completes the import when no row is pending.

`Imports.Controller` reads the body, up to the configured size, and its rows with
`Imports.read_file/1`: `ImportFile` knows the lines and their order, and
`ImportRecord` the fields of each. It reads a line at a time and stops at the
first that is not valid, so blank lines, or lines over the limit, take no
memory. Only then it calls `Imports.accept_file/3`, so a file that is
rejected opens no transaction. The `AcceptFile` use case stores the rows
through the `ImportRecorder` port, which `ImportStore` implements, and since
step 11.30 records `import_created` itself, in the same transaction.

```mermaid
sequenceDiagram
  participant C as Client
  participant I as Imports.Controller
  participant U as Imports, AcceptFile
  participant A as Audit
  participant F as ImportFile, ImportRecord
  participant DB as PostgreSQL
  C->>I: POST /api/v1/imports, JSON Lines
  I->>I: read the body, up to Imports.max_bytes()
  I->>F: read_file(content)
  alt a line is not valid
    F-->>I: the line's number and the reason
    I-->>C: 422, naming the line
  else every line is valid
    F-->>I: rows
    I->>U: accept_file(partner, rows, actor)
    U->>A: record_with(:import_created, actor, change, entry_of)
    A->>DB: begin
    A->>U: change
    U->>DB: insert the import and its rows, pending
    A->>DB: insert the audit entry, commit
    I-->>C: 202 with the import
  end
```

| Status | Code | When |
| --- | --- | --- |
| `202` | | The file is stored; the answer has the import's `status` and `totalRows` |
| `413` | `file_too_large` | Over `IMPORT_MAX_BYTES`, 10 MB by default |
| `413` | `too_many_lines` | Over `IMPORT_MAX_LINES`, 50,000 by default, without the blank ones |
| `415` | | The body is not `application/jsonl` |
| `422` | `empty_file` | No lines |
| `422` | `line_too_long` | A line is over 10,000 bytes |
| `422` | `invalid_json` | A line is not a JSON object |
| `422` | `unknown_record` | Its `record` is neither `customer` nor `operation` |
| `422` | `invalid_field` | A field is missing or of another type |
| `422` | `customer_after_operation` | The customers do not come first |

The errors of a line start their `detail` with its number, such as
`line 3:`. Only the first one is reported. Any other field of a record is
ignored, and a value that breaks a rule of the members or the ledger, such as a
negative amount, is accepted, to be the outcome of its row.

`Imports.Pipeline` is a Broadway pipeline that serves every import:

```mermaid
flowchart LR
  Upload[ImportStore.insert_import] -->|rows and pg_notify, one transaction| DB
  DB -. NOTIFY import_rows_pending, on commit .-> Arrivals[RowArrivals]
  Arrivals -. rows_pending .-> Producer
  DB[(imports.rows)] -->|pending rows, oldest first| Producer
  Producer -->|partition by partner and customer| P1[processor 1]
  Producer --> P2[processor 2]
  Producer --> P3[processor 3]
  Producer --> P4[processor 4]
  P1 & P2 & P3 & P4 -->|ApplyRow| Facades[Members and Ledger facades]
  P1 & P2 & P3 & P4 -->|SettleRows, a failed row at once| DB
  P1 & P2 & P3 & P4 -->|outcomes| Batcher[batcher, up to 100 or 500 ms]
  Batcher -->|SettleRows, in one transaction| DB
  Batcher -->|the imports it ends| Notifier[CompletionNotifier port]
  Batcher -. acknowledges .-> Producer
```

- `Pipeline.Producer` reads as many pending rows as the processors demand
  through the `RowQueue` port, which `ImportStore` implements. With none left,
  it reads again at once when an import's rows are stored or some of its rows
  are acknowledged, since step 11.7, and otherwise after the fallback poll, 30
  seconds by default, which also covers an unavailable database. It is also
  the acknowledger of its messages, so it knows which rows are in the pipeline,
  still pending in the database, and leaves them out. It takes no operation of
  an import while a customer of it is pending.
- A processor calls the `ApplyRow` use case, which tries an unexpected error
  three times in place, and then fails the row with `internal_error`. It waits
  for an unavailable database, however long, with `Infrastructure.Outage`. A row
  that failed is settled at once, before the customer's next row, since applying
  it later could go well: a rejected redemption, after an earn. One
  processor takes all the rows of a customer, in their order.
- The batcher calls the `SettleRows` use case, which, in one transaction, stores
  the outcomes, adds them to the progress of their imports, completes those left
  without pending rows, and notifies each through the `CompletionNotifier` port,
  which records its `import.completed` webhook event since step 10.6. If it
  cannot, the rows are acknowledged all the same and those applied stay pending,
  so the producer reads them again, and applying them twice changes nothing. The
  same holds when the whole pipeline dies: step 10.7 kills it halfway through a
  file, and [the walkthrough](IMPORTS_WALKTHROUGH.md#see-it-recover) shows how
  to see it.
- Storing an import's rows runs `pg_notify` on `import_rows_pending` in the
  same transaction, so the notification arrives only once they are committed,
  since step 11.7. `PipelineSupervisor` starts `RowArrivals`, the adapter of
  the `RowArrivals` port that `config.exs` names, before the pipeline: it
  listens on a connection of its own outside the pool, which reconnects by
  itself, and sends `:rows_pending` to the pipeline's producers. A
  notification lost while it reconnects waits for the poll. `LISTEN` needs a
  session connection, which Neon's direct `DATABASE_URL` is, and not a pooler
  in transaction mode.
- `PipelineSupervisor` starts the whole pipeline again when any of its
  processes dies, since step 10.11. Broadway starts again some of them by
  themselves, but the rows that a dead one had would stay in flight for the
  producer, and never end, and a new producer would send again those that the
  processors still have. `Pipeline.Watchdog` monitors every stage, and stops
  when one dies; and Broadway's own `max_restarts` is 0, so when a processor
  dies no other takes later rows of its customers.

`ApplyCustomer` looks for the customer reference among the partner's
enrolments with `Members.fetch_member_by_reference/2`. It enrols an unknown one
with `Members.enrol/3`, without a notice, and changes only the name of a known
one, with `Members.rename/2`; a missing or blank name or email changes nothing.

`ApplyOperation` finds the customer's wallet through `Members` and `Ledger`, and
calls `Ledger.earn_points/4` or `Ledger.redeem_points/4` as the actor that
uploaded the file, with `notify: false`, so it records no webhook event.
Since step 11.28 the ledger records each operation in the audit log, so it
loads the transaction back and reads the member's email to describe it: an
operation takes up to 18 queries, seven more than before. The idempotency
key is `import:<partner id>:<operationId>`: an operation applied or uploaded
again answers its first transaction and moves no points. The row keeps the
public id of its transaction.

A row fails with one of these reasons. Those of a customer:

| Reason | When |
| --- | --- |
| `email_mismatch` | The known customer has another email |
| `already_enrolled` | Another customer of the partner has that email |
| `name_required`, `email_required` | An unknown customer comes without it |
| `name_too_long`, `customer_reference_too_long` | Over 100 characters |
| `email_invalid_format` | The email is not one |

Those of an operation:

| Reason | When |
| --- | --- |
| `unknown_customer` | The partner has no such customer, as when its enrolment failed |
| `insufficient_balance` | A redemption of more points than the customer has |
| `program_not_found` | The partner has no program with that currency |
| `idempotency_key_reused` | Its `operationId` was another operation's |
| `amount_not_positive`, `amount_too_large` | The amount is not from 1 to 1,000,000,000 |
| `external_reference_too_long` | Over 255 characters |

And `internal_error`, of either, an unexpected error three times.

Since step 10.5 whoever may upload a partner's files also follows its imports:

| Operation | `operationId` | Answer |
| --- | --- | --- |
| `GET /api/v1/imports` | `listImports` | `200`, a page of imports, newest first, with their progress |
| `GET /api/v1/imports/:id` | `getImport` | `200`, an import with its progress |
| `GET /api/v1/imports/:id/rows` | `listImportRows` | `200`, a page of its rows, by line; `filter[status]` keeps those `pending`, `applied`, or `failed` |

Another partner's import answers `404`. The `ReviewImports` use case reads them
through the `ImportHistory` port, which `ImportStore` implements too. The
progress, `pendingRows`, `appliedRows`, and `failedRows`, is in the import since
step 10.12, so reading it reads none of its rows. An `importRows` resource has
the row's `line`, `record`, `customerReference`, `status`, `reason`, and
`transactionId`, and its other fields as `data`. Its id is the import's and the
line, joined by a colon.

### CORS

`LoyaltyEngineApi.Cors` defines the policy of
[D9](DECISIONS.md#d9-configure-through-environment-variables-and-restrict-cors),
and the `Corsica` plug applies it in the endpoint, before the router.

```mermaid
flowchart LR
  Browser[Browser client] -->|Origin| Corsica[Corsica plug]
  Corsica -->|allowed_origin?/2| Cors[LoyaltyEngineApi.Cors]
  Cors -->|reads| Config[CORS_ALLOWED_ORIGINS from runtime.exs]
  Corsica -->|preflight: halts and answers| Browser
  Corsica -->|other requests| Router
```

- Origins come from `CORS_ALLOWED_ORIGINS` and are checked on each request. No
  origin is allowed unless it is configured.
- Allowed origins may use `GET`, `POST`, `DELETE`, and, since step 8.26,
  `PUT`, which sets the webhook endpoint, send `Accept`, `Content-Type`,
  `Idempotency-Key`, `X-CSRF-Token`, and, since step 7.17, `X-Partner-Id`
  (D52), make preflight requests, and send credentials, which the session
  cookie needs. An allowed origin is always exact, so credentials never reach
  a wildcard. Browsers do not send bearer tokens, so `Authorization` is not
  allowed.
- An origin that is not allowed, or a preflight for another method or header,
  gets no CORS headers.
- CORS belongs to the HTTP adapter and needs no domain port.

### Configuration

`.tool-versions` pins Erlang/OTP 29.1.2 and Elixir 1.20.5, and both
applications require Elixir `~> 1.20`. The configuration follows
[D9](DECISIONS.md#d9-configure-through-environment-variables-and-restrict-cors)
and [D11](DECISIONS.md#d11-apply-the-local-configuration).

```mermaid
flowchart LR
  Envrc[.envrc, optional] -. loaded by the shell .-> Env[Environment variables]
  Fly[Fly.io env and secrets] -. production .-> Env
  Env -->|PG*, DEV_DATABASE, PORT, HEALTH_CHECK_TIMEOUT_MS, PAGE_*, CORS_ALLOWED_ORIGINS, SIGN_IN_URL, MAIL_FROM, RESEND_API_KEY, WEBHOOK_ENCRYPTION_KEY, DEMO_LINKS_ENABLED, CLIENT_IP_HEADER, tuning| Runtime[config/runtime.exs]
  Env -->|PG*| Compose[Docker Compose]
  Runtime --> Repo[loyalty_engine: Repo]
  Runtime --> Health[loyalty_engine: Health time limit]
  Runtime --> Page[loyalty_engine: page sizes]
  Runtime --> Endpoint[loyalty_engine_api: endpoint and CORS]
  Runtime --> Identity[loyalty_engine: sign-in URL and mailer]
  Runtime --> Encryption[loyalty_engine: EncryptedBinary key, production]
  Runtime --> Tuning[validities, throttle, import limits and pipeline, Oban queue and pruner]
  Compose -->|127.0.0.1 only| DB[(PostgreSQL, postgres_data volume)]
  Repo --> DB
```

- Development and test read `PGHOST`, `PGPORT`, `PGUSER`, and `PGPASSWORD`.
  Defaults apply only when a variable is unset. Development also reads
  `DEV_DATABASE`, `loyalty_engine_dev` when unset, which `mix requests` sets
  to its throwaway database.
- `config/runtime.exs` starts with its helpers, including `fixed_in_test`,
  which gives tests a fixed value, and then has one section per area: server
  and network, database, shared infrastructure, Identity, Imports, and
  Webhooks. Each module is configured in one block, and what production alone
  requires stays inside its section (step 11.13).
- Production requires `DATABASE_URL` and `SECRET_KEY_BASE`, and reads
  `POOL_SIZE`, `10` when unset, and `PHX_HOST`, the public host of generated
  URLs behind the platform's HTTPS proxy. It connects to the database with TLS
  and drops the query parameters of `DATABASE_URL`, such as `sslmode`, which
  Postgrex does not accept. A release starts the HTTP server itself.
- Development and production read `HEALTH_CHECK_TIMEOUT_MS`, `2000` when
  unset, and `CORS_ALLOWED_ORIGINS`, with no origin when unset. The test
  environment ignores both and uses `2000` and `https://client.test`, so a
  developer's `.envrc` cannot change test results.
- Development and production read `PAGE_DEFAULT_SIZE`, `20` when unset, and
  `PAGE_MAX_SIZE`, `100` when unset; the default cannot exceed the maximum.
  The test environment uses `20` and `100`.
- An invalid `PORT`, `PGPORT`, `POOL_SIZE`, `HEALTH_CHECK_TIMEOUT_MS`,
  `PAGE_DEFAULT_SIZE`, `PAGE_MAX_SIZE`, or `CORS_ALLOWED_ORIGINS` stops startup
  with an error that names the variable and contains no values.
- Development and production read `SIGN_IN_URL`, the web client's sign-in
  page, and `MAIL_FROM`, the sending address. Development defaults to
  `http://localhost:5173/sign-in` and `sign-in@localhost`; production
  requires `SIGN_IN_URL` and `RESEND_API_KEY` and sends with Resend. Since
  step 11.13 a required variable that is set but empty stops startup, like
  an unset one. Tests use
  `https://app.test/sign-in` and `sign-in@mail.test`.
- Every environment sets `demo_receiver_url`, the demo receiver's URL for
  each partner, from `PHX_HOST` in production and from `PORT` elsewhere, and
  `allow_local_http`, true outside production (step 8.5).
- `DEMO_LINKS_ENABLED` sets `demo_links_enabled`, whether the operators'
  demo links sign in: on with `true` or `1`, off otherwise, and always on in
  tests (step 8.21, D65).
- Production requires `WEBHOOK_ENCRYPTION_KEY`, 32 random bytes in Base64,
  the key of `Infrastructure.EncryptedBinary`, and stops startup without it or with
  another length. Development and tests use a fixed key from
  `config/config.exs`, for local use only. Oban is configured there too; tests
  use its `:manual` testing mode and route the webhook client's requests to a
  `Req.Test` stub through `req_options`.
- Since step 11.9 development and production read 13 settings that tune
  behavior, each a positive integer with the value the code had as its default
  (D70): the validities of sign-in links, invitations, sessions, and email
  verifications; the throttle's window and limits; the import file's size and
  lines; the import pipeline's processors and batch size; and the webhook
  queue's concurrency and the pruner's age. Tests use the defaults.
  [The configuration](CONFIGURATION.md) lists them. The code reads them at run
  time, so `SignIn`, `VerifyEmail`, `Sessions.Throttle`, `ImportFile`, and
  `Pipeline` keep no copy, and the mailer writes each link's validity from
  them.
- `CLIENT_IP_HEADER` names the header with the client's address behind a
  proxy, `fly-client-ip` by default in production and none elsewhere; empty
  uses the peer's address. An invalid name, like an invalid tuning setting,
  stops startup.
- Docker Compose has a health check and publishes PostgreSQL only on the
  loopback address.

### Deployment

The demo runs on Fly.io with its database on Neon (D22). [The deployment
guide](DEPLOYMENT.md) has the setup and the commands.

```mermaid
flowchart LR
  Main[push to main] --> Quality[quality job]
  Main --> Requests[requests job: mix requests]
  Quality -->|passes| Deploy[deploy job: flyctl deploy]
  Requests -->|passes| Deploy
  Deploy --> Builder[Fly remote builder: Dockerfile]
  Builder --> Release[release loyalty_engine_api]
  Release -->|release_command| Migrate[LoyaltyEngine.Release.migrate]
  Migrate --> Neon[(Neon PostgreSQL, TLS)]
  Release --> Machine[Fly machine in fra, stops when idle]
  Proxy[Fly HTTPS proxy] -->|/api/health check| Machine
  Machine --> Neon
```

- One release holds both applications. The `Dockerfile` builds it with the
  versions of `.tool-versions` and runs it on Debian slim as `nobody`.
- `fly.toml` sets the app, the region, `PHX_HOST`
  (`api.loyalty-engine.tolbier.com`), the internal port `8080`,
  `CORS_ALLOWED_ORIGINS` with the deployed web client's origins, the release
  command, and the readiness health check, which sends
  `X-Forwarded-Proto: https` because the endpoint redirects plain HTTP.
- `fly.toml` also sets `SIGN_IN_URL` and `MAIL_FROM`, and
  production reads the client address of rate limits and of API keys from
  `Fly-Client-IP`, which Fly.io's proxy sets, overwriting any value a client
  sends, as step 11.18 checked (D47), unless `CLIENT_IP_HEADER` names
  another.
- Secrets, `DATABASE_URL`, `SECRET_KEY_BASE`, `RESEND_API_KEY`, and
  `WEBHOOK_ENCRYPTION_KEY`, are set with `fly secrets`, never in the
  repository. So is `DEMO_LINKS_ENABLED`, though not secret, so that it
  changes without a deployment (D65).
- The `requests` job runs `mix requests` on every pull request and push to
  `main`, next to `quality`, and both must pass to merge and to deploy
  ([D41](DECISIONS.md#d41-run-the-request-files-against-a-throwaway-server)).

```mermaid
sequenceDiagram
  participant Script as mix requests
  participant DB as PostgreSQL
  participant Server as mix phx.server :4100
  participant Httpyac as httpyac
  Script->>DB: drop, create, and migrate loyalty_engine_requests
  Script->>DB: create the operator requests@example.com
  Script->>Server: start with DEV_DATABASE and PORT
  Script->>Server: poll GET /api/health until 200
  Script->>Httpyac: send --env requests --all
  Httpyac->>Server: every request file, top to bottom
  Script->>Server: stop, on success or failure
  Script->>DB: drop loyalty_engine_requests
```

`mix requests` runs the script `bin/requests` with its arguments. The script
never touches the development server on port 4000 or its
database, and it stops when its port is already in use.

### Hexagonal structure

The domain follows
[D7](DECISIONS.md#d7-use-a-hexagonal-architecture-with-enforced-boundaries), as
revised by [D19](DECISIONS.md#d19-split-members-and-wallets-into-the-accounts-and-loyalty-contexts)
and [D20](DECISIONS.md#d20-use-ecto-schemas-as-the-context-entities).

| Element | Role |
| --- | --- |
| Facade | Inbound port of a context; delegates each operation to a use case |
| Use case | Orchestrates one business action through ports |
| Entity | Ecto schema of the context, whose changesets hold the business rules |
| Port | Behaviour that states what the context needs and its guarantees |
| Adapter | Implements the ports of a role with a concrete technology |

- `loyalty_engine` owns the domain: contexts, use cases, entities, ports, and
  the persistence adapters, together with `Repo` and the migrations.
- `loyalty_engine_api` is the inbound HTTP adapter. It owns routing,
  controllers, the JSON:API representation, CORS, and HTTP integration tests.
  It calls only the public facades.

Solid arrows are calls at runtime. Dotted arrows show which module implements a
port.

```mermaid
flowchart LR
  Client[API client] -->|HTTP, JSON:API| Router
  subgraph API[loyalty_engine_api: inbound adapter]
    Router --> Controller
  end
  subgraph Domain[loyalty_engine]
    Facade[Context facade] -->|delegates| UseCase[Use case]
    UseCase -->|changesets| Entity[Entity]
    UseCase -->|calls through| Port[Port behaviour]
    Adapter[Ecto adapter] -. implements .-> Port
    Adapter --> Repo[LoyaltyEngine.Infrastructure.Repo]
  end
  Controller --> Facade
  Repo --> DB[(PostgreSQL)]
```

A controller validates the shape of the request, calls a facade, and renders the
result. The domain returns its own results, without HTTP statuses or JSON:API
structures.

| From | May use | Must not use |
| --- | --- | --- |
| HTTP adapter | Context facades | Use cases, entities' changesets, ports, adapters, `Repo` |
| Use cases | Entities, ports, other facades, `Repo.transact/1` | Adapters, queries, HTTP |
| Entities | `Ecto.Schema`, `Ecto.Changeset` | `Repo`, ports, HTTP |
| Persistence adapter | Its ports, entities, Ecto, `Repo` | HTTP |
| Bridge in `Bridges` | The port it implements, other contexts' facades | Their use cases, adapters, `Repo` |

A facade is the only part of a context that other code calls. No domain module
names an adapter: the configuration does.

Between contexts, a use case calls the other context's facade, as `EnrolMember`
calls `Ledger.open_wallet/1`. A context's adapter never implements another
context's port. When a direct call would make a cycle, or make the core depend
on an integration, the caller defines a port and a bridge in
`LoyaltyEngine.Bridges` implements it with the other context's facade, as
`Bridges.MovementWebhooks` implements the ledger's `MovementNotifier` with
`Webhooks.record_movement/2` (D62).

### Dependency injection

Configuration selects one adapter for each port, under the port's own key (D38).
The use case that calls a port reads its adapter with `Config.fetch!/2` under
that key where it uses it, and a test selects the port's Mox double through the
test configuration. For example, `EnrolMember` reads `member_enroller` and
`enrolment_notifier`, `OpenWallet` reads `wallet_opener`, `ListWallets` and
`ListWalletsByMembers` read `wallet_lister`, `EarnPoints` reads `points_earner`,
and `CheckReadiness` reads `database_checker`. One adapter can serve several
keys, as `LedgerStore` does. Each capability's adapters are configured under the
capability module, as `LoyaltyEngine.Health` does.

- `LoyaltyEngine.Infrastructure.Config.fetch!/2` reads a value configured
  under a capability, such as the adapter of a port or a setting. It is internal
  to the domain and raises if the capability or the key is not configured.
  Domain modules alias it as `Config`; files under `config/` keep Elixir's own
  `Config`.
- Each port defines `@type t :: module()` for the modules that implement it, and
  the use case specs its adapter lookup with that type, for example
  `DatabaseChecker.t()`. It documents the role; `@behaviour` and `@impl` check
  the callbacks at compile time.
- In tests, `config/test.exs` selects one Mox double for each port, defined in
  the domain test support by `LoyaltyEngine.PortDoubles` as
  `<Context>.<Port>Mock`. Expectations belong to the test process, so these
  tests can run async, and Mox checks that the double follows the behaviour.
  `PortDoubles.stub_with_adapter/1` stubs the doubles of every port an adapter
  implements with that adapter, and a test can still `expect/3` one call to
  fail, as the enrolment rollback test does with `WalletOpenerMock.open/1`.

### Tests

Test files mirror the paths of the modules they test, and each test module
declares one type with `@moduletag`, as decided in
[D13](DECISIONS.md#d13-tag-tests-by-type): `:unit`, `:integration`, or `:http`.
A conventions test in each application enforces it for every test module,
parsing each file so text inside strings does not count. The HTTP application's
conventions test also checks that every route of the router is requested by
a file of `requests/` (D39). Every HTTP test that reads a controller's
response also checks it with `ConnCase.assert_documented/1` against the schema
its operation declares for that status (D40).

| Type | Current tests |
| --- | --- |
| `:unit` | Which addresses a webhook delivery may connect to, IPv4 and IPv6, The import pipeline's producer, with its demand, rows in flight, polling, and the notifications and acknowledgements that wake it, the imported file, its lines, records, and limits, with Mox, The webhook signature against the Standard Webhooks example and its verification, which rejects a changed body or id, another secret, an expired timestamp, and missing headers, the AES-256-GCM `EncryptedBinary` type with a fresh IV and its rejection of an altered value, the `User` changeset and roles, the API key's secret, changeset, and address ranges, the sign-in mailer with Swoosh's test adapter, the throttle and the client's address behind a proxy, Health, Ledger, and Partners facades with Mox, the program changeset, the enrolment and ledger transaction changesets, the earn request and its fingerprint, `Infrastructure.Config` and `Infrastructure.Page`, `JsonApi.ErrorJSON`, runtime configuration, conventions |
| `:integration` | The import pipeline from pending rows to outcomes, the event of an import's end and its retry, its recovery when the pipeline is killed halfway through a file, a stored file that wakes it at once through `LISTEN`/`NOTIFY`, before its poll, with the ledger reconciled and a rejected redemption still rejected, and when each of its processes dies alone, its wait for an unavailable database, a row whose outcome is not stored, the operations that wait for their customers and a file uploaded again, and each result of a customer and of an operation, the import store with a file of many rows and its constraints, The Members facade with Mox inside the Ecto sandbox, the Ecto database probe, member store, wallet store, ledger store, program store, and partner store against PostgreSQL, the partner's scope in each store, the ledger's committed concurrency, retries, and partial failures, enrolment, its notice, and reads across the contexts, two partners enrolling one member, the Identity facade with its stores and a mocked mailer, the user, token, and API key stores against PostgreSQL, the `create_user`, `create_partner`, and `seed_members` tasks, the Ledger's movements with their notification in one transaction, the webhooks from a movement to its signed delivery to the checked address of its host, an endpoint or a delivery refused at a private or reserved address, its retries, and its failure, with a `Req.Test` stub and `Oban.Testing`, end to end with Oban draining the queue: a failing endpoint retried after its backoff until delivered, a delivery given up after 8 attempts with each one recorded, a failed event redelivered under the same id with its attempts continuing, a retried movement delivered once, and each delivery verified with the partner's secret, and the management of the endpoint and the events, and direct checks of the table constraints and the ledger's triggers |
| `:http` | The upload of a file by a partner user, an API key, and an operator, each reason to reject it, and the imports with their progress and rows, Health, members, wallets, programs, transactions, sessions, users, API keys, webhook endpoint and events, the demo receiver with its verification, chosen failures, and inbox, and API description controllers, the partner's scope over HTTP, the `Auth` plug's credentials and CSRF check, rate limits, error rendering, CORS |

Most integration tests run inside the Ecto sandbox, whose transaction never
commits. The ledger's concurrency tests in `LedgerStoreConcurrencyTest` commit
for real instead, as decided in
[D33](DECISIONS.md#d33-verify-concurrency-with-committed-transactions-outside-the-sandbox):
each operation runs on its own connection through
`Sandbox.unboxed_run/2`, concurrent operations start together as tasks, each
test uses its own program, and the cleanup deletes its rows with the ledger's
triggers turned off for that transaction only.

Since step 10.7 the imports' `RecoveryTest` commits for real too, with the
sandbox in its `:auto` mode, so each process has its own connection: the test
kills the pipeline's processes while they use them, and PostgreSQL rolls their
transactions back. Each test uses its own partner, and since step 10.14 deletes
only the rows of that partner and its customers.

Async tests run at once, each in its own sandbox transaction, and the unique
indexes on `lower(email)` of `identity.users` and `members.members` make a
transaction wait for another that inserted the same email. Two tests that
insert two shared emails in opposite orders would deadlock, so since step 11.6
every email of an async test file carries a tag of its own after the readable
local part, such as `ada.t07@example.com`, and emails built in a loop add the
same tag or `System.unique_integer/1`. Only the files that run alone keep
untagged emails. A new async test follows its file's tag.

```mermaid
sequenceDiagram
  participant T as Test process
  participant W as Task 1..8
  participant DB as PostgreSQL
  T->>W: start, each with its own connection
  W-->>T: ready
  T->>W: go
  W->>DB: concurrent redeem, earn, or reverse, committed
  T->>DB: check balances and rows of the test's program
  T->>DB: cleanup with triggers off for one transaction
```

`mix quality` runs the whole quality gate of
[D6](DECISIONS.md#d6-adopt-the-reference-quality-gate), locally and in the
GitHub Actions workflow `.github/workflows/quality.yml`, against PostgreSQL.
Changes reach `main` only through pull requests whose `quality` check passes,
as decided in
[D15](DECISIONS.md#d15-merge-into-main-only-through-pull-requests-that-pass-ci).
The `Checks comment` workflow, `.github/workflows/checks-comment.yml` with
`.github/scripts/checks-comment.sh`, keeps the outcome and link of every job
in one comment of the issue that the pull request closes, before and after the
merge (step 11.23).

```mermaid
flowchart LR
  Audit[hex.audit and deps.audit: no retired or vulnerable dependency] --> Sobelow[Sobelow, both applications]
  Sobelow --> Compile[compile with warnings as errors]
  Compile --> Format[format check]
  Format --> Unused[unused dependencies]
  Unused --> Credo[Credo, strict]
  Credo --> OpenApi[OpenAPI documents match the code]
  OpenApi --> Dialyzer
  Dialyzer --> Tests[tests with coverage, domain at least 90%]
```

## Planned design

This section describes only what is not built yet. Everything else is described
in the current state above.

- The ledger of section 6 is part of the `Ledger` context, so a wallet, its
  movements, and their locks stay in one context (D19). Its tables exist since
  step 6.7, and the earn, the redemption, and the reversal since steps 6.8
  to 6.10. Each member account keeps a balance projected in the
  same transaction as its entries; a system account's balance is the sum of
  its entries (D27).
- The exchange of section 14 will touch two member accounts in one
  transaction. The store already updates member balances in ascending account
  id and debits with one conditional update that locks only the member's
  account row (D27).
- Every points movement requires an `Idempotency-Key` header, and the earn
  already applies the key in the domain. A retry with the same request gets the
  original `201` response, and a reused key for another request gets `422`
  (D28).

```mermaid
flowchart LR
  UseCase[earn, redeem, or reversal use case] -->|one call| Store[ledger store adapter]
  Store -->|one database transaction| Tx[insert transaction]
  Tx --> Entries[insert entries that sum to zero]
  Entries --> Balances[update member balances, debits only where balance >= amount]
  Balances -->|no row updated| Rollback[insufficient balance, nothing is stored]
  Reconcile[reconciliation, D34] -.->|sum of entries equals balance| Balances
```

- Section 7 completes identity and access (D42). Sign-in with magic links,
  the session cookie with CSRF protection, and personal tokens exist since
  step 7.5, and partners, their programs and users, and the scope of the
  ledger to a partner since step 7.6 (D45). Enrolled customers, partner API
  keys, and required credentials exist since steps 7.7 to 7.9 (D46 to D48),
  and the operator's views of every partner and member since step 7.10
  (D49); the onboarding of partners comes next.

```mermaid
flowchart LR
  Person([Operator, partner user, or member]) -->|email| Link[magic link]
  Link -->|verified| Session[session cookie or personal token]
  System([Partner system]) --> Key[API key]
  Session --> Scope{roles and partner}
  Key --> Scope
  Scope --> Partner[partner endpoints, scoped to its programs]
  Scope --> Operator[operator endpoints]
  Scope --> Wallet[member's own wallets, since step 9.2]
```

- Section 9 serves members (D67); since step 9.3 they sign in, and every
  role stays in one session, since step 9.2 they read their own wallets
  and movements, and since step 9.4 they link the members enrolled with
  their other emails.

- One owner controls each transaction. For an operation of a persistence port,
  the owner is its adapter; a use case that spans contexts, such as
  `EnrolMember`, opens it with `Repo.transact/1`.
- Persistence adapters are tested against PostgreSQL, because only these tests
  can verify atomicity, locking, constraints, and idempotency.
- Contexts do not depend on each other's persistence internals, and PostgreSQL
  stays the source of truth for durable state.
- OTP processes and real-time events are added only when a roadmap step needs
  them.

The business rules are listed in section 4 of [the brief](CHALLENGE.md), and
the tables in [the data model](DATA_MODEL.md).
