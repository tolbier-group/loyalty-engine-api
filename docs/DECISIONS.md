# Design decisions

This document records design decisions, their reasons, and their consequences.
A decision describes what was agreed, not what is implemented. See
[the architecture](ARCHITECTURE.md) for the current state.

## D1. Keep decisions in this document

**Context.** Section 13 of [the brief](CHALLENGE.md) suggests ADRs under
`docs/architecture/` or another agreed location. The reference guide uses one
numbered file per decision under `docs/decisions/`.

**Decision.** This document is the agreed location.

**Reason.** One document is enough for a project of this size.

**Consequences.** Neither of those directories is created. A changed decision
is recorded here together with the reason for the change.

## D2. Use an umbrella with two applications

**Context.** Section 2 of the brief states that the backend is an umbrella with
two applications. LE-001 suggests `mix phx.new loyalty-engine-api --no-html
--no-assets`, a command that does not create an umbrella.

**Decision.** Keep the umbrella: `loyalty_engine` for the domain and
persistence, and `loyalty_engine_api` for HTTP. The dependency goes only from
the API to the domain. Section 2 replaces the LE-001 command.

**Reason.** The brief declares the umbrella as an explicit architectural
decision. Separate applications declare their own dependencies, which makes the
boundary between the domain and Phoenix explicit. A single application was the
alternative: it is simpler, but that boundary would rest only on conventions or
additional tooling.

**Consequences.** `loyalty-engine-api` names the repository, while
`loyalty_engine_api` names the HTTP application. The applications share the
configuration, lockfile, and build, and they are not deployed independently.
The shared build does not strictly prevent forbidden calls. D7 adds `Boundary`
to check the allowed dependencies.

## D3. Start from scratch

**Context.** Section 2 of the brief says that the backend will be bootstrapped
again, mentions an existing API contract and approved design decisions as
sources of requirements, and discusses earlier Git history.

**Decision.** The project starts from scratch. No code, API contract, or design
decision is carried over from an earlier version.

**Reason.** The project owner confirmed this starting point.

**Consequences.** This decision replaces that paragraph of the brief. The
requirements come from the brief, [the roadmap](REQUIREMENTS.md), and the
decisions in this document.

## D4. Follow JSON:API and postpone OpenAPI

**Context.** Section 2 of the brief mentions JSON:API and OpenAPI adapters.
Section 5 asks for JSON over HTTP with consistent shapes, and for a contract
that can be documented with OpenAPI later. The reference guide treats both as
optional.

**Decision.** The API follows the [JSON:API specification][jsonapi]. OpenAPI is
postponed and has no roadmap step yet.

**Reason.** JSON:API defines standard conventions for resources and errors, so
the project does not need to invent them. Plain JSON was the alternative: it is
simpler and less verbose, but every convention would be a project decision.

**Consequences.**

- Requests and responses with a body use the `application/vnd.api+json` media
  type.
- Resource identifiers are strings in responses, whatever their storage type.
- Errors use the top-level `errors` array. This replaces the reference guide's
  `error` object. Error codes must be stable and must not expose internal
  details.
- The generated error renderer does not follow the specification yet. D17
  defines the error format, implemented in step 5.4. Since step 3.1, the `:api`
  pipeline accepts `application/vnd.api+json` through the `jsonapi` format.
- The health response must also be a valid JSON:API document. D8 defines it.

[jsonapi]: https://jsonapi.org/format/

## D5. Apply the reference guidance selectively

**Context.** Section 2.1 of the brief asks to follow the guidance of the
`ctv_os_phoenix_challenge` project where it fits. The review covered
`docs/project_guide/`, `docs/BOUNDARIES.md`, and `docs/REQUIREMENTS.md`, plus
the outline and selected passages of `docs/DOMAIN.md`.

**Decision.** Adopt, adapt, postpone, or discard the guidance as listed below.
The brief and later decisions prevail over the reference guidance.

**Reason.** The general principles fit this project. Its domain, tooling, and
some of its contracts do not, and several topics belong to later roadmap steps.

### Adopted

- Organize the domain by business capability. Each context has one public
  facade and owns its persistence.
- Controllers validate the shape of the input, call a facade, and translate the
  result. Business rules stay in the domain, which knows nothing about HTTP.
- Contexts use each other's public APIs and avoid Ecto associations to each
  other's schemas.
- Enforce invariants in the application and, where possible, in the database.
- One owner controls each transaction.
- Test each responsibility and the complete flow, with deterministic tests that
  do not rely on sleeping. Test concurrency with independent database
  connections.
- Before the first deployment, migrations build the current model from an empty
  database. Applied production migrations are never rewritten.

### Adapted

- The HTTP application named `example_app_web` in the guide corresponds to
  `loyalty_engine_api`.
- HTTP contracts and errors follow D4.
- The guide's document layout and templates are not copied. This project keeps
  the documents linked from the [README](../README.md), and will describe the
  data model in `DATA_MODEL.md`, starting in step 5.1.
- The Definition of Done in section 11 of the brief replaces the guide's
  delivery checklist.

### Postponed

| Topic | When it is decided |
| --- | --- |
| Identifiers, pagination, and error details | Step 5.1 |
| Balance, locking, and idempotency | Steps 6.2 to 6.6 |
| Releases, backups, and recovery | Before deployment |

The guide uses `/health` and `/ready`, while the brief requires
`GET /api/health`. The brief's path prevails, and D8 decides the rest.

D9 decides environment variables and CORS. The quality gate is decided in D6.
The guide treats `Boundary` as optional and uses behaviours only for real
boundaries; D7 goes further. D7 also decides who owns the transaction behind a
persistence port.

### Discarded

- LiveView guidance, which the brief excludes.
- The CTV OS domain, its importer, and its agent-specific instructions.
- The CTV OS boundary map. It describes another domain and keeps a mutual
  dependency between models, which this project should avoid.

## D6. Adopt the reference quality gate

**Context.** The brief asks for tests, formatting, and lint checks where
configured. The reference guide runs a single quality command, both locally and
in CI. The generated `precommit` alias rewrites the format instead of checking
it, and runs no static analysis or coverage.

**Decision.** Step 4.1 provides one command, used locally and in CI, that runs:

1. Compilation with warnings as errors.
2. A format check that does not rewrite files.
3. Credo in strict mode.
4. Dialyzer.
5. All tests, with at least 90% line coverage of the domain application.

**Reason.** A single command keeps local and CI checks equal. Dialyzer checks
the type specifications that the project requires, and adopting these tools
while the code base is small avoids a later cleanup.

**Consequences.** Credo and Dialyzer become new dependencies, and the first
Dialyzer run is slow. The coverage threshold is a minimum, not evidence that
business rules are verified. The API still requires its own tests, although it
is outside the coverage threshold. Until step 4.1, this gate does not exist.

Step 4.1 implemented it as follows:

- The command is `mix quality`, an alias of the umbrella that runs in the test
  environment. It also checks that the lockfile has no unused dependencies, and
  it forces the compilation so every warning is shown, including `Boundary`
  violations.
- The generated `precommit` alias is removed, so there is only one command.
- Credo and Dialyzer are dependencies of the umbrella project, only for
  development and test, and run over both applications. Credo uses its default
  configuration.
- Dialyzer keeps its PLTs in `priv/plts/`, ignored by Git, and adds `ex_unit`
  to them because the test support uses it.
- Coverage uses Elixir's own tool. The domain application sets the 90%
  threshold and ignores its test support modules; the API application shows its
  summary without a threshold.
- The GitHub Actions workflow `.github/workflows/quality.yml` runs the command
  with a PostgreSQL service, the versions of `.tool-versions`, and a cache of
  dependencies, build, and PLTs keyed by OS, versions, and lockfile.
- Each kind of defect was checked to make the command fail: a format defect, a
  compiler warning, a `Boundary` violation, a Credo issue, a Dialyzer contract
  error, a failing test, and a coverage regression.

Step 11.15 amends it: the command first runs `mix hex.audit`, which fails when
a locked dependency has a security advisory or was retired. Until then nothing
ran it, and `mint`, which delivers the webhooks to the URLs that partners
choose, had a critical advisory, among others in `hpax`, `decimal`, and
`phoenix`, which the same step updated. The audit asks Hex for the advisories,
so the gate needs the network, as `mix deps.get` already did in CI, and a new
advisory can fail a change that did not touch the dependencies: it must be
fixed by updating the dependency before the change merges.

Step 11.21 amends it again. `mix hex.audit` reports the retired packages, not
the advisories of the GitHub advisory database, so the gate now also runs:

- `mix deps.audit`, of `mix_audit`, which fails on a locked dependency with a
  known advisory. It clones the community database of Elixir advisories on
  each run, from GitHub, which CI already reaches. An advisory that does not
  apply is ignored with `--ignore-advisory-ids`, with its reason next to it.
- Sobelow, Phoenix's security scanner, over both applications, which fails
  on any finding. Its two findings were false positives, skipped with
  `# sobelow_skip` and the reason in the code: the API reference's page,
  whose title and document's URL are constants, and the import pipeline's
  watchdog, whose atoms are the stages that Broadway already registered. A
  new finding is fixed, or skipped the same way after review.

## D7. Use a hexagonal architecture with enforced boundaries

**Context.** The brief asks for clear domain boundaries and warns against
unnecessary abstractions. The reference guide organizes code by business
capability, treats `Boundary` as optional, and uses ports only when a real
boundary needs them. The project owner wants this architecture to include
screaming architecture, hexagonal architecture with ports and adapters,
dependency injection, and boundaries.

**Decision.**

- **Screaming architecture.** Directories and modules are named after business
  capabilities.
- **Inbound side.** The public facade of each context is its inbound port. It
  needs no behaviour. The HTTP application is an inbound adapter.
- **Outbound ports.** External or replaceable dependencies get a port when they
  appear. Persistence also gets a port. A port is a behaviour owned by the
  context that uses it.
- **Persistence ports.** Their operations follow use cases, not generic reads
  and writes. Each contract states its guarantees, such as atomicity and
  idempotency. The adapter owns the transaction that provides them.
- **Dependency injection.** Configuration selects each adapter. The facade
  reads it and passes the adapter explicitly to the use case. Tests of a use
  case pass a test double. No injection container is used. Step 5.2 replaced
  this rule: the module that calls a port reads its adapter from the
  configuration (D19).
- **Test doubles.** Since step 3.1, tests use Mox: `config/test.exs` selects a
  Mox double of each port, and each test sets its own expectations. Mox owns
  per-test isolation, so these tests can run async, and it rejects doubles that
  do not follow the behaviour.
- **Persistence code.** `Repo` and migrations stay in `loyalty_engine`. Ecto
  schemas and queries belong to the persistence adapter of their context. Use
  cases and rules use neither them nor `Repo`. No third application is added.
- **Shared infrastructure.** Since step 3.1, modules shared by capabilities that
  are not a capability, `Repo` and the configuration reader, live under
  `LoyaltyEngine.Infrastructure`, so the top level shows only capabilities and
  the OTP entry point. Module names follow their paths.
- **Adapter names.** Since step 3.1, adapters are named after the library they
  use, such as `Adapters.Ecto`, not after the database. Ecto makes the queries
  portable; behavior that depends on PostgreSQL, such as locking, is stated in
  each port contract.
- **HTTP layout.** Since step 3.1, the HTTP application groups code by
  capability, as the domain does, with shared JSON:API code under
  `LoyaltyEngineApi.JsonApi`. The generated `controllers/` folder is gone.
- **Enforcement.** Step 2.1 configures the `Boundary` library before any domain
  code exists. Boundaries are declared as modules appear.

**Reason.** The project owner wants these approaches in a project built to
learn. Ports make the dependencies of the core explicit, and `Boundary` checks
the allowed ones at compile time. Persistence is the main outbound dependency
planned so far. Operations that follow use cases keep concurrency guarantees
visible in the contract.

**Consequences.**

- There are more modules and indirection than in plain Phoenix contexts, even
  while each port has only one production adapter.
- Part of a rule, such as checking the balance safely during a redemption, must
  be guaranteed by the persistence adapter.
- A test double can verify orchestration, but not atomicity, locking,
  constraints, or idempotency. Adapters need tests against PostgreSQL.
- Port contracts use domain types, not Ecto schemas or changesets. D20 replaced
  this rule: context entities are their Ecto schemas.
- A single transaction across contexts is not covered by this decision. Step
  5.1 avoided one for members and wallets with a single context (D16).
- `Boundary` becomes a new dependency. It does not verify runtime behavior or
  database coupling, so reviews are still needed.

## D8. Expose a single readiness health endpoint

**Context.** The brief requires `GET /api/health` to return a successful JSON
response when the API is available. It leaves open whether the endpoint checks
the database, and notes that liveness and readiness have different meanings.
The reference guide uses separate endpoints for them.

**Decision.** `GET /api/health` is the only health endpoint, and it reports
readiness: it succeeds only if the API can query PostgreSQL. There is no
separate liveness endpoint.

| Result | Status | Body |
| --- | --- | --- |
| Ready | `200` | `{"meta": {"status": "ok"}}` |
| Database unavailable | `503` | See the error document below |

```json
{"errors": [{"status": "503", "code": "service_unavailable"}]}
```

Both responses use these rules:

- `Content-Type: application/vnd.api+json` and `Cache-Control: no-store`.
- No version, environment, time, server name, exception message, or connection
  detail.
- The endpoint works without an `Accept` header, with `*/*`, and with
  `application/vnd.api+json`.

The check works as follows:

- The controller calls the public `Health` facade, which uses an outbound port.
  An Ecto adapter implements the port by running `SELECT 1`, and
  configuration selects it, as D7 requires.
- The facade returns a domain result, either `:ok` or
  `{:error, :unavailable}`, without HTTP details.
- The facade calls the port directly. This is an exception to the flow in D7,
  because a use case that only delegates would add nothing. Step 5.2 removed
  the exception for consistency: the facade delegates to the `CheckReadiness`
  use case (D19).
- The time limit is two seconds by default, including the wait for a database
  connection. Since step 3.1, `HEALTH_CHECK_TIMEOUT_MS` can change it, so it can
  stay below the timeout of the deployment platform's health check.

Step 3.1 implemented it as follows:

- Configuration selects the adapter under
  `config :loyalty_engine, LoyaltyEngine.Health, database_checker: ...`, read
  through `LoyaltyEngine.Infrastructure.Config.fetch!/2`. Every facade uses it
  for the adapters and settings of its capability.
- The query `:timeout` limits only the query: waiting for a free connection is
  not bounded, and took more than five seconds while the pool reconnected. The
  adapter therefore runs `SELECT 1` in a task and gives up after the limit.
- `runtime.exs` reads the limit into
  `config :loyalty_engine, LoyaltyEngine.Health, readiness_time_limit_ms: ...`.
  The facade passes it to the port as `check(time_limit_ms)`, so every
  implementation receives the same limit instead of reading configuration.
- `application/vnd.api+json` is registered as the `jsonapi` format, with a
  `Jason` format encoder, so the endpoint can also render errors for it.
- The responses set the media type without a `charset` parameter, which
  JSON:API does not allow.

**Reason.** The project owner wants a single endpoint with readiness semantics.
A metadata-only document is valid JSON:API, while a resource would need an
artificial type and identifier. Disabling caches prevents an old response from
looking like a current check. Going through a port keeps the HTTP adapter away
from `Repo`, and a test double can reproduce the failure.

**Consequences.**

- A `200` means that the query worked at that moment. It does not prove that
  migrations are applied or that every operation works.
- A database outage produces a `503` even though the API is running. A platform
  should not restart the API because of it. How the deployment platform uses
  the endpoint must be decided before deployment.
- Frequent checks query the database and may prevent a provider from suspending
  it when idle. Review the check frequency and the cost with the provider.
- The adapter must be tested against PostgreSQL.
- General JSON:API content negotiation, including `406` and `415` responses, is
  decided in D17 and implemented in step 5.4. Until then, the API does not fully
  comply with that part of the specification.

## D9. Configure through environment variables and restrict CORS

**Context.** The brief asks for environment-driven configuration, safe example
files, local CORS, and CORS restricted to configured origins outside local
development. The generated development and test settings hardcode the database
connection, Docker Compose publishes PostgreSQL on every interface, and there
is no frontend client planned.

**Decision.**

### Environment variables

| Variable | Environments | When unset |
| --- | --- | --- |
| `PGHOST` | Development, test | `localhost` |
| `PGPORT` | Development, test | `5432` |
| `PGUSER` | Development, test | `postgres` |
| `PGPASSWORD` | Development, test | `postgres` |
| `PORT` | All | `4000` |
| `HEALTH_CHECK_TIMEOUT_MS` | Development, production | `2000`, added in step 3.1 (D8); fixed to `2000` in test |
| `CORS_ALLOWED_ORIGINS` | Development, production | No allowed origins; fixed to `https://client.test` in test |
| `PAGE_DEFAULT_SIZE` | Development, production | `20`, added in step 5.3 (D18); fixed to `20` in test |
| `PAGE_MAX_SIZE` | Development, production | `100`, added in step 5.3 (D18); fixed to `100` in test |
| `DATABASE_URL` | Production | Startup fails |
| `SECRET_KEY_BASE` | Production | Startup fails |

- The other generated variables, `ECTO_IPV6` and `MIX_TEST_PARTITION`, keep
  their behavior. D10 removes `DNS_CLUSTER_QUERY`.
- `POOL_SIZE` sets the production pool size, `10` when unset. Since step 2.6
  it must be a whole positive integer, or startup fails like an invalid port.
- Database names stay fixed and different for development and test.
  `MIX_TEST_PARTITION` is still appended to the test database name.
- `.envrc.example` is committed, and `.envrc` stays ignored. `.envrc` is only
  needed to override defaults. It can be loaded with `source .envrc` or with
  `direnv`, which is optional.

### Local safety

- Docker Compose publishes PostgreSQL only on `127.0.0.1`, and uses the same
  configurable user, password, and port. It only sees variables loaded in the
  shell that runs it.
- The development and test `secret_key_base` values stay in the repository.
  They are for local use only and must never be reused in production.

### CORS

- `CORS_ALLOWED_ORIGINS` is a comma-separated list of exact origins with the
  form `http(s)://host[:port]`. `*` is not allowed.
- Tests configure a fixed fictitious origin.
- Allowed origins may use `GET` and `POST`, send the `Accept` and
  `Content-Type` headers, and make `OPTIONS` preflight requests.
- Browser credentials, such as cookies, are not allowed.
- Step 6.6 decides the idempotency key header, which must then be added to the
  allowed headers. Step 6.6 added `Idempotency-Key` (D28).

Step 3.2 implemented it as follows:

- The `Corsica` library applies the policy, as a plug in the endpoint before the
  router. It handles preflight requests and the `Vary` header, so the project
  does not reimplement them. A custom plug was the alternative.
- `LoyaltyEngineApi.Cors`, next to the endpoint, holds the plug options and
  checks each origin on each request through a `{module, function, args}`
  origin, because the endpoint plugs are initialized at compile time in
  production.
- `runtime.exs` validates `CORS_ALLOWED_ORIGINS` with `URI.parse/1`: each origin
  needs an `http` or `https` scheme, a host, a valid port, and no path. A set
  but empty value allows no origin.
- The test environment ignores `CORS_ALLOWED_ORIGINS` and always allows the
  fictitious `https://client.test`, so the tests do not depend on the shell.
- An invalid preflight request gets `200` without CORS headers, so the browser
  rejects it. A request from an origin that is not allowed gets no
  `vary: origin` header; this must be reviewed once responses can be cached.

### Invalid values

The application does not start if a port is invalid, or if a CORS origin is `*`
or does not have the expected form. The error names the variable to fix and
does not show secrets.

**Reason.** Local defaults let the project run without extra setup, while
variables allow a different environment without editing code. Requiring the
variables was the alternative: it keeps local values in one place, but adds a
setup step and CI configuration. An empty origin list grants no browser access
until a client needs it. Failing at startup reveals a wrong configuration
early.

**Consequences.**

- A missing or unloaded `.envrc` silently uses the local defaults.
- Changing the database credentials does not change those of an already
  initialized PostgreSQL volume. The README must warn about it once the
  variables are supported.
- A browser client needs its origin added before it can call the API. CORS does
  not affect `curl` or server clients, and it is not authentication.
- Step 2.2 implements the variables and the Docker Compose changes, and step
  3.2 implements CORS.

## D10. Trim the scaffold, pin versions, and set the first boundaries

**Context.** Step 2.1 reviews the generated umbrella. It had no HTML, asset, or
LiveView dependencies, and the domain did not refer to the API application, but
it kept browser-oriented settings and features that no requirement needs.

**Decision.**

- Remove the browser leftovers: cookie sessions, `Plug.MethodOverride`, static
  files, the LiveView signing salt and commented socket, development routes and
  watchers, the static asset manifest, the HTML controller format, and the
  `:urlencoded` and `:multipart` parsers.
- Remove Gettext and its translations.
- Remove `DNSCluster` and `DNS_CLUSTER_QUERY`.
- Remove the `Phoenix.Ecto.CheckRepoStatus` development plug. Step 2.4 also
  removed the unused `phoenix_ecto` dependency, the `ecto_repos` setting of the
  API application, and the Ecto steps of its test alias. Only the domain
  application declares the repository and prepares the database.
- Disable `debug_errors` in development.
- Keep PubSub, the channel helper, and verified routes.
- Step 2.7 removed `LoyaltyEngineApi.Telemetry` and the `telemetry_metrics`
  and `telemetry_poller` dependencies. Nothing reported its metrics, and its
  poller had no measurements. Phoenix and `Plug.Telemetry` still emit request
  events, which the logger uses.
- Require Elixir `~> 1.20`, and pin Erlang/OTP 29.1.2 and Elixir
  1.20.5-otp-29 in `.tool-versions`.
- Replace the generated text of the application READMEs with each
  application's responsibility and rules. The root README documents how to run
  the project.
- Step 2.8 removed the generated example comments and commented-out code from
  configuration, Mix projects, and code, and rewrote the generated
  documentation of the root modules, the error renderer, and the test cases to
  describe this project. Comments only explain project decisions or lines whose
  reason is not obvious.
- Use `Boundary` 0.12.0 with these first boundaries:

| Boundary | `deps` | Additional `exports` | Checked apps |
| --- | --- | --- | --- |
| `LoyaltyEngine` | None | `Health`, since step 3.1 | `loyalty_engine_api` |
| `LoyaltyEngineApi` | `LoyaltyEngine` | None | None |

- A boundary always exports its root module, so the API may use
  `LoyaltyEngine`, but not internal modules such as `LoyaltyEngine.Infrastructure.Repo`.
- `Boundary` checks an application only when a boundary depends on it or lists
  it in `check: [apps: ...]`. `LoyaltyEngine` lists the API application, so a
  domain reference to it is a `Boundary` violation. Step 2.3 added this check.

- `LoyaltyEngine.DataCase` is the only exception. As test support, it is a
  top-level boundary with its checks disabled, because `ConnCase` in the API
  application reuses its sandbox setup. Since step 2.5, both test helpers also
  enable the manual sandbox through it instead of naming `Repo`.

**Reason.** The API serves no user interface, has no planned translations
because errors use stable codes, and clustering is a non-goal. PubSub and
channels are needed by the real-time step. `CheckRepoStatus` checks the database
before the router, so it could interfere with the `503` response of D8; this
case was not reproduced. Exporting no additional modules prevents the API from using
internal modules such as `Repo`. The debug page answered a JSON request with a stack
trace and local paths, so development did not show the error contract that
clients receive.

**Consequences.**

- Development has no debug error page.
- No VM measurement events are emitted. Choosing a metrics reporter must add
  the poller and metric definitions back.
- Elixir 1.17 to 1.19 are no longer supported.
- Development no longer warns about a missing database or pending migrations.
- When the API test suite runs on its own, its tests that use `ConnCase`
  require the test database to exist; from the umbrella root, the domain suite
  creates and migrates it first.
- Cookie sessions, static files, or translations must be added again if a
  requirement needs them.
- Each public module of the domain other than its root, such as a context
  facade, must be exported before the API can use it.
- `Boundary` reports violations as compiler warnings. Only compilation with
  `--warnings-as-errors` fails because of them, and `mix test` alone does not
  enforce them. The quality gate of D6 must keep that option.
- Parsing of `application/vnd.api+json` request bodies must be verified when an
  endpoint receives them.

## D11. Apply the local configuration

**Context.** Step 2.2 implements the variables and local safety rules of D9.
Docker Compose used the external volume `pgdata`, which containers of other
local projects also use, and which had to be created by hand.

**Decision.**

- `config/runtime.exs` reads the `PG*` variables in development and test.
  `dev.exs` and `test.exs` keep the database names and the remaining options.
- A function in `runtime.exs` validates `PORT` in every environment, and
  `PGPORT` in development and test. A port must be a whole integer from 1 to
  65535. The error names the variable and contains no values. Since step 2.6,
  the same function validates `POOL_SIZE` in production.
- The HTTP port comes only from `runtime.exs`; `test.exs` sets no port.
- A default applies only when a variable is unset. An empty port is invalid,
  and other empty variables are passed as they are. Docker Compose uses the
  `${VAR-default}` form to behave in the same way.
- Docker Compose manages its own `postgres_data` volume.
- Docker Compose names the container after the project. Since step 2.9 there is
  no fixed `container_name`, so Compose projects with different names and ports
  can run at the same time.
- Docker Compose has a TCP health check, and the documented command waits for
  it with `docker compose up -d --wait`.
- Development no longer sets `show_sensitive_data_on_connection_error`.
- The configuration is tested by evaluating `runtime.exs` with
  `Config.Reader.read!/2`.
- Since step 3.2, the test environment uses fixed values for the settings that
  only tune behavior, `CORS_ALLOWED_ORIGINS` and `HEALTH_CHECK_TIMEOUT_MS`, and
  ignores those variables. A developer's `.envrc` therefore cannot change test
  results. Tests still read the `PG*` variables, because they need the local
  database.

**Reason.** One place reads the connection, and testing the file checks the real
configuration without a module that only exists for it. A volume per project
avoids sharing data and credentials, and works in a clean checkout. Waiting for
the health check prevents `mix setup` from running before PostgreSQL accepts
connections. Connection errors must not show sensitive data.

**Consequences.**

- The new volume starts empty. Data in the previous `pgdata` volume is not
  migrated or deleted.
- The configuration tests change environment variables, so they do not run
  asynchronously.
- Connection errors in development show less detail.
- Docker Compose does not validate `PGPORT` with the same rules and reports its
  own errors.

## D12. The assistant implements started tasks

**Context.** Section 10 of the brief says that the learner writes the
implementation and the assistant mentors and reviews.

**Decision.** For every task that the assistant starts, it plans and implements
it, and the project owner reviews the result before it is committed. Outside a
started task, the assistant keeps the advisory role. This replaces that part of
section 10. Test-driven development and the Definition of Done still apply, and
`AGENTS.md` records the working rule.

**Reason.** The project owner decided it while starting step 2.2.

**Consequences.** Learning relies on reviewing the work, so the owner must still
be able to explain the implementation and its trade-offs.

## D13. Tag tests by type

**Context.** The project owner wants the type of every test to be clear. Test
files mirror the paths of the modules they test, which is the Elixir convention
and the one in the reference guide.

**Decision.**

- Every test module declares exactly one type with `@moduletag`:

| Tag | Meaning |
| --- | --- |
| `:unit` | One piece in isolation, without the database or HTTP |
| `:integration` | Runs against the real PostgreSQL test database |
| `:http` | Exercises the HTTP contract through `Phoenix.ConnTest` |

- Test paths keep mirroring the code. There are no `unit/` or `integration/`
  directories.
- A conventions test in each application fails when a test file declares no
  type or more than one, through `LoyaltyEngine.TestTypes` in the domain test
  support. Since step 5.10 it parses each file with `Code.string_to_quoted!/2`
  and checks every `defmodule` of the file on its own, so a second, untagged
  test module fails and a tag inside a string or heredoc does not count. It
  first counted text matches per file, which missed both cases (D21).
- The case templates do not add the tag, so it stays visible in each file.

**Reason.** Tags make the type visible and filterable without splitting the
tests of one module across directory trees, and without moving a file when its
type changes. Directories by type were the alternative.

**Consequences.**

- `mix test --only unit`, `--only integration`, or `--only http` runs one type.
  The domain test alias still prepares the database, so PostgreSQL must be
  running for any of them.
- A new test module must declare its type, or the conventions test fails.
- Adding the tag to existing files does not rename their tests, because their
  titles and bodies do not change.

## D14. Keep a requests file for every controller

Superseded by D39 in step 6.24.

**Context.** The HTTP tests use `Phoenix.ConnTest`, which calls the endpoint
inside the test process. The project owner wants a way to try every use case of
the endpoints against a running server.

**Decision.**

- `apps/loyalty_engine_api/requests/` holds one `.http` file per controller,
  named after its capability folder, such as `health.http` for
  `health/controller.ex`.
- Each file contains one request per use case of its endpoints, including
  failures, with the expected result in a comment. A case that needs a special
  setup, such as a stopped database, explains how to prepare it.
- The files use the format shared by the VS Code REST Client and the JetBrains
  HTTP client, with a `{{baseUrl}}` variable. Since the Fly.io deployment (D22),
  the environment of the client sets it, `local` or `prod`, instead of each
  file: `.vscode/settings.json` for VS Code and `http-client.env.json` next to
  the files for JetBrains. A line that starts with `###`
  separates requests, so only the title of each request uses it.
- Every task that adds or changes an endpoint adds or updates its requests in
  the same change. The conventions test of the HTTP application fails when a
  controller has no requests file.

**Reason.** The requests live next to the HTTP code they exercise, document the
contract in a runnable form, and complement the automated tests with manual
checks against a real server. Placing them at the repository root was the
alternative, but they belong to the HTTP application.

**Consequences.**

- The conventions test checks that each controller has a file, not that the file
  covers every use case; reviews must check that.
- The requests need a running server and, for most cases, PostgreSQL. They are
  not part of `mix test`.

## D15. Merge into main only through pull requests that pass CI

**Status.** Accepted; amended in step 11.23, which shows a pull request's
checks in the issue it closes, and on 2026-12-13, when tasks became draft pull
requests for review.

**Context. Step 4.1 added `mix quality` and a CI workflow, but CI only reports
after a push: a commit that breaks the checks can still reach `main`. The project
owner wants to guarantee that `main` never receives such a commit, and the flow
must stay easy for a single maintainer.

**Decision.**

- A GitHub ruleset on the default branch requires a pull request and the
  `quality` check of the CI workflow, and forbids direct pushes, force pushes,
  and deleting the branch. It requires no approving review, so the owner can
  merge their own pull requests.
- Pull requests are merged by squash, so each task stays a single commit on
  `main` with its `[RM_X_Y]` subject. Merged branches are deleted.
- Auto-merge is enabled: a pull request merges as soon as the check passes.
- Each task is published from a branch named after it, such as `rm-4-1`,
  linked to its issue. Since 2026-12-13 the task's pull request opens as a
  draft for review, with a `Closes #N` line that links it to the issue; the
  `task-approve` workflow marks it ready, enables auto-merge, waits for the
  check, and only then comments on the issue and marks it Done.
- Since step 11.23 the `Checks comment` workflow keeps one comment in the
  issue that a pull request closes, rewritten each time a run of `Quality` or
  `API reference` is requested or completes: every job of the pull request's
  head commit and, after the merge, of `main`, with its outcome and link. It
  runs on `workflow_run`, so from the default branch's copy of itself, checks
  out only `.github/scripts`, never the pull request's code, and writes with
  the workflow's own token.

**Reason.** Only a rule enforced by GitHub guarantees that a failing commit
cannot reach `main`. A local `pre-push` hook can be skipped and must be
installed in each clone. Squash merges keep the history as readable as before,
and auto-merge removes the wait.

**Consequences.**

- Every change, including documentation, goes through a pull request.
- Publishing a task waits for CI, a few minutes, or longer when the Dialyzer PLT
  cache is rebuilt.
- If CI fails, the task is not published: the branch and the pull request stay
  open until a fix passes.

## D16. Model members and wallets in one Members context

**Status.** Superseded by D19 for the contexts, the ports, and the internal
ids. The fields, constraints, and public ids still apply.

**Context.** Section 5 adds members and wallets. A member has one wallet in the
initial model, and creating a member must create its wallet. D7 left open the
context limits and who owns a transaction across contexts.

**Decision.**

- One context, `LoyaltyEngine.Members`, owns `Member` and `Wallet`. The fields,
  relationships, and invariants are in [the data model](DATA_MODEL.md).
- Each table has two identifiers. `id` is a `bigserial` internal primary key,
  used by foreign keys, that never leaves the persistence adapter. `public_id`
  is a unique UUID generated by the application, the identity that the domain
  contract and the API use.
- The email is unique without regard to case, through a unique index on
  `lower(email)`, without the `citext` extension.
- The outbound port `LoyaltyEngine.Members.Ports.MemberRegistrar` has operations
  that follow the use cases:
  - `register(attrs)` creates a member and its wallet atomically, and returns
    `{:error, :email_taken}` for a repeated email. Its adapter owns the
    transaction, as D7 requires.
  - `list(page)`, `fetch(public_id)`, and `fetch_wallet(member_public_id)`.
- Pure rules validate the name and email and return domain errors per field;
  the database also enforces uniqueness, presence, and length.
- The wallet stores no balance. Until step 6.2 decides the balance strategy, a
  wallet has no movements and its balance is `0`.
- The ledger of section 6 is a separate context with its own tables, which
  refers to wallets by id. If it needs locks, it locks its own rows.
- Editing and deleting members or wallets are out of scope for section 5.

**Reason.** A wallet is created with its member and is one to one, so a single
context makes the creation a single adapter operation, with no transaction
across contexts. Separate `Members` and `Wallets` contexts were the alternative,
but they would need a shared unit of work only for this relationship. The
project owner chose two identifiers: an integer key keeps foreign keys and
indexes compact, and a public UUID, already a string in JSON:API, does not
reveal how many resources exist. A UUID primary key was the alternative.

**Consequences.**

- The context limit is revisited if wallets gain behavior unrelated to members.
- The adapter translates between `public_id` and `id`, and lookups by public id
  use its unique index. Internal ids must never appear in results or responses.
- The ledger must not depend on the persistence internals of `Members`; it uses
  the public facade, for example to check that a wallet exists.
- A transaction across contexts is still not needed. If one appears, it needs
  its own decision.
- Since step 5.6, the API does not assume one wallet per member (D17). Allowing
  several would change only the domain and the database: drop the unique index
  on `wallets.member_id`, remove `{:error, :wallet_exists}` or give it a new
  meaning, and decide how `register` chooses which wallets to open. Reading a
  member's wallets is already a list.
- `GET /api/members/:id/wallets` relies on every member having at least one
  wallet: it answers `404` when the member's wallet total is `0`, without
  asking `Accounts`. If a member could ever have no wallets, for example after
  closing one, the endpoint must check that the member exists again.

## D17. Define the JSON:API documents, errors, and content negotiation

**Context.** D4 adopted JSON:API, but the generated error renderer still
returns `errors` as an object, and D8 left general content negotiation for step
5.1.

**Decision.**

- Resources: `members`, with the attributes `name` and `email`, a `wallet`
  relationship, and `links.self`; and `wallets`, with the attribute `balance`
  and a `member` relationship. The JSON:API `id` of a resource, and of its
  relationships, is its `public_id` (D16).
- Requests with a body use the document
  `{"data": {"type": "members", "attributes": {...}}}`. A different `type` is
  rejected, and a client-generated `id` gets `403`, as the specification
  requires from a server that does not accept them.
- Every error response, including the endpoint's rendered errors, uses the
  top-level `errors` array, with objects that have `status`, `code`, `title`,
  `detail`, and, for invalid input, `source.pointer`.

| Case | Status | `code` |
| --- | --- | --- |
| A field is missing, too long, or badly formatted | `422` | `required`, `too_long`, or `invalid_format` |
| The email is already used | `422` | `taken` |
| Malformed body or unknown query parameter | `400` | `bad_request` |
| Unknown member | `404` | `not_found` |
| A body without `Content-Type: application/vnd.api+json` | `415` | `unsupported_media_type` |
| An `Accept` header that admits no JSON format | `406` | `not_acceptable` |
| Client-generated `id` | `403` | `client_generated_id` |

- Codes are stable; titles and details are English text for developers and may
  change without notice, as step 8.11 did. Clients decide on `status`, `code`,
  and `source.pointer`, never on a `title` or a `detail`. No error exposes SQL,
  constraint names, or exception messages.
- `Accept` keeps working without a header, with `*/*`, `application/json`, and
  `application/vnd.api+json`, as D8 defined for the health check.

**Reason.** One error format for every response lets clients handle errors in
one way, and stable codes separate what clients rely on from readable text.
Validation failures use `422`, which the specification recommends for
semantically invalid documents.

**Consequences.**

- `LoyaltyEngineApi.JsonApi.ErrorJSON` must change to the `errors` array, and
  its tests with it. This also changes the health check's unknown route errors.
- Domain errors must map one to one to codes, so new domain errors need a code.

Step 5.4 implemented it and settled the details the decision left open:

- The `wallet` relationship of a member has only a `related` link to
  `/api/members/:id/wallet`, without `data`, so listing members does not read
  wallets from the `Loyalty` context. Step 5.6 replaced it, as described below.
- A document whose `data.type` is not `members` gets `409 Conflict`, as the
  JSON:API specification requires.
- `{:error, :wallet_exists}` cannot happen for a new member, so it is a `500`
  without a code of its own.
- Errors that the endpoint raises, such as an unknown route, a malformed body,
  or an unacceptable `Accept` header, take their code from the status, such as
  `not_found`, `bad_request`, or `not_acceptable`, and their title from its
  reason phrase.

Step 5.7 fixed two edge cases found in the 5.5 review (D21):

- The media type check runs in the endpoint before `Plug.Parsers`, for every
  request with a body, so a malformed `application/json` body gets `415`, not
  the parser's `400`, and future write endpoints need no plug of their own.
- The name length is counted in code points, as the database's `char_length`
  does, so a name that the changeset accepts always fits the constraint.

Step 5.6 made the wallet API independent of one wallet per member, so allowing
several later changes only the domain and the database:

- A wallet is its own resource at `GET /api/wallets/:id`, read through
  `Loyalty.fetch_wallet/1` by its public id. The ledger of section 6 can address
  movements under it.
- `GET /api/members/:id/wallet` became the paginated collection
  `GET /api/members/:id/wallets`, read only through `Loyalty.list_wallets/2`.
  It answers `404` when the member's wallet total is `0`, which can only mean
  that the member does not exist (D16). It replaces the single wallet endpoint
  of the brief.
- The member's relationship is `wallets`, with the identifiers of the member's
  wallets in `data` and a `related` link to that collection. A to-many
  `related` link is one URL for the whole collection, and resource identifiers
  carry no links, so member documents include the wallet resources by default
  in the top-level `included` array, where each has its `links.self`
  `/api/wallets/:id`, as JSON:API allows. The members endpoints read the
  wallets of a whole page with one `Loyalty.list_wallets_by_members/1` query,
  so listing members costs one extra query, not one per member. An `include`
  query parameter to turn this off was left for when a client needs it.
- A `wallets` resource has a `member` relationship with only `data`, the
  public id of its member, which `Loyalty` stores (D19). The API reads a wallet
  from `Loyalty` directly, without resolving the member in `Accounts`.

## D18. Paginate collections and share the JSON:API code

**Context.** Listing members needs pagination, and the health controller holds
JSON:API code that several controllers will repeat.

**Decision.**

- Collections use `page[number]` and `page[size]`, with 20 items by default and
  at most 100, in a stable order by the internal `id`, which follows the order
  of insertion.
- Paginated responses include `links` with `first`, `prev`, `next`, and `last`,
  and `meta.total`. Invalid page values or unknown query parameters get `400`.
- `LoyaltyEngineApi.JsonApi` holds the shared code: the media type and headers,
  content negotiation, error documents, and pagination links. The health
  controller moves to it in step 5.4.

**Reason.** Offset pagination with page numbers is simple and is the style that
JSON:API documents. Cursor pagination is more stable under concurrent inserts
and is adopted if a requirement needs it. Shared code keeps every controller
consistent.

**Consequences.**

- Concurrent inserts may move items between pages, and `meta.total` and the page
  are two queries that may not match exactly.
- The domain receives validated page values, not raw query parameters. Step
  5.3 implemented them as `LoyaltyEngine.Infrastructure.Page`, shared by every
  context that lists a collection: `Page.new/1` returns
  `{:error, :invalid_page}` for values that are not integers in range. The
  default and maximum sizes are configured with `PAGE_DEFAULT_SIZE` and
  `PAGE_MAX_SIZE`, `20` and `100` when unset, and are fixed in test. The API
  parses the query parameters into integers in step 5.4. Since step 5.7, a
  page whose offset does not fit in a PostgreSQL bigint is also
  `{:error, :invalid_page}`, so a huge page number gets `400`, not `500`.

## D19. Split members and wallets into the Accounts and Loyalty contexts

**Context.** D16 put members and wallets in one `Members` context to avoid a
transaction across contexts. The project owner prefers a member in an accounts
context and a wallet in a loyalty context. The loyalty context will also own the
ledger of section 6, so the wallet, its movements, and their locks stay in one
context.

**Decision.**

- `LoyaltyEngine.Accounts` owns members, and `LoyaltyEngine.Loyalty` owns
  wallets. They replace the `Members` context of D16.
- `Accounts.register/1` calls the `Accounts.UseCases.RegisterMember` use case,
  which lives in the `use_cases/` folder of its context. It validates the
  data with `Member.registration_changeset/1` and then, in one transaction,
  creates
  the member through its `MemberRegistrar` port and opens the wallet through the
  public facade `Loyalty.open_wallet/1`. If either fails, nothing is stored.
- The use case opens the transaction itself with
  `Infrastructure.Repo.transact/1`, which rolls back when the function returns
  an error. The `WalletOpener` port of `Loyalty` joins the caller's transaction.
  The use case reads its `member_registrar` adapter from the `Accounts`
  configuration itself, instead of receiving it from the facade. This replaces
  the D7 rule that facades pass adapters to use cases as arguments: tests
  already select doubles through the configuration, and the use case already
  reached `Loyalty` and `Repo` without arguments. Step 5.8 renamed the key to
  `member_store`: one key per adapter, not per port (D21).
  `Loyalty.open_wallet/1` delegates to the `Loyalty.UseCases.OpenWallet` use
  case in the same way, and so does `Health.check_readiness/0` to
  `Health.UseCases.CheckReadiness`, so every operation of a context or a
  capability is a use case. `Health` also became its own boundary.
  A `UnitOfWork` port was tried and removed: `Infrastructure` already exports
  `Repo`, the transaction is not a replaceable detail, and the port only spared
  one test a database connection. `Repo.transaction/1` was not used because it
  commits when the function returns an error.
- `wallets.member_id` is a foreign key to the member's `public_id`, a UUID, not
  to the internal `id`. A context refers to an entity of another context by its
  public identity, so no internal id crosses the `Accounts` and `Loyalty`
  contexts, and `Loyalty` can render a wallet's member without asking
  `Accounts`. Step 5.2 first used the internal `id`, for compactness; step 5.6
  changed it, rewriting the `wallets` migration before any production data.
- `Boundary` enforces the direction: `Accounts` depends on `Loyalty` and
  `Infrastructure`, `Loyalty` depends only on `Infrastructure`, and
  `Infrastructure` exports `Repo` and `Config`. The `Loyalty` schema has no Ecto
  association to the `Accounts` schema.
- The Ecto adapters translate only their unique indexes: a repeated email into
  `{:error, :email_taken}` and a second wallet into `{:error, :wallet_exists}`.
  Any other database failure raises. `Ecto.Multi` was avoided because Dialyzer
  reports a false opaque-type error on it.

**Reason.** The loyalty context will own the wallet and its ledger, which keeps
the balance and its locks in one place. A transaction owned by the use case is
the reference guide's pattern for operations across contexts, and it can be
tested: a failing wallet store leaves no member. A reference by `public_id`
keeps each context the owner of its internal ids, at the cost of a 16-byte
UUID key instead of an 8-byte integer, which is irrelevant at this scale.

**Consequences.**

- Two Mox doubles and two facades replace one context.
- This is an exception to D7: use cases may open a transaction with `Repo`, but
  they read and write tables only through their ports. Tests of a use case that
  opens one need the Ecto sandbox and are integration tests.
- `Loyalty` must be able to run inside a transaction it does not own.
- Each facade answers for its own entities. Since step 5.6, `Loyalty` lists a
  member's wallets with `Loyalty.list_wallets/2` and fetches a wallet with
  `Loyalty.fetch_wallet/1`, by public ids, without asking `Accounts`. Step 5.3
  had read the wallet through `Accounts.fetch_member_wallet/1`. Step 5.6 tried
  an `Accounts.list_member_wallets/2` use case and then an
  `Accounts.fetch_member/1` call before the listing, and removed both, because
  they only checked that the member exists (D16). Each read has its own port,
  `MemberLister`, `MemberFetcher`, `WalletLister`, and `WalletFetcher`,
  implemented by the existing Ecto stores.
- The internal member id never leaves `Accounts`, so neither `Loyalty` nor the
  HTTP adapter can render it.

## D20. Use Ecto schemas as the context entities

**Context.** D7 required port contracts to use domain types instead of Ecto
schemas, so step 5.2 had a domain struct and a private Ecto schema per table,
and adapters converted one into the other. The project owner prefers the
idiomatic Phoenix style.

**Decision.**

- Each context entity is its Ecto schema: `LoyaltyEngine.Accounts.Member` and
  `LoyaltyEngine.Loyalty.Wallet`. Ports return these schemas, and there is no
  separate persistence schema or conversion.
- The schema also defines its changesets, which hold the business validation
  as well as casting and the translation of database constraints. For example,
  `Member.registration_changeset/1` holds the registration rules, and
  `Member.error_codes/1` turns its errors into one code per field. A separate
  `Accounts.Registration` module of pure rules was tried and removed, because
  it validated the same fields as the changeset in a second place. Ports that
  create an entity receive its valid changeset.
- `Ecto.Schema` and `Ecto.Changeset` are part of the domain; `Ecto.Repo` and
  queries stay in the adapters. The only exception is that a use case may open
  a transaction with `Repo.transact/1` (D19).
- There are no Ecto associations between contexts. `Wallet.member_id` is a plain
  field, and `Wallet.balance` is virtual.

**Reason.** It removes a struct and a conversion per entity, and it is the
style that Phoenix documents. `Ecto.Schema` describes data and does not need a
database; persistence remains behind ports.

**Consequences.**

- This replaces the D7 rule that port contracts use domain types instead of Ecto
  schemas.
- Schemas carry `__meta__` and their table fields, so the HTTP adapter must
  render only the fields of the JSON:API documents, never the whole struct.
- Preloads and associations must not cross context boundaries; `Boundary` and
  reviews check it.
- Step 5.5 reviews whether this choice still holds with the first persisted
  contexts.

## D21. Keep the conventions reviewed in step 5.5 and simplify their wiring

**Context.** Step 5.5 reviewed the whole project with `/roadmap-review RM*`,
by Claude and Codex independently and then in a two-round debate, to check that
the ports, adapters, layout, and conventions of D7, D13, D14, and D20 still help
with the first persisted contexts.

**Decision.**

- Kept: every operation of a context or capability is a use case behind its
  facade, even when it only calls a port (D19); removing `OpenWallet` was
  proposed and rejected.
- Kept, and replaced by D39 in step 6.24: one `.http` file per controller with
  one request per use case,
  including failures (D14), although HTTP tests cover the same cases.
- Kept: Ecto schemas as context entities with their changesets (D20).
- Simplified in step 5.8, and reverted by step 6.23 (D38): one configuration
  key and one Mox double per adapter instead of per port, while the port
  behaviours stay one per operation. The
  keys are `member_store`, `wallet_store`, and `database_checker`, named after
  the adapter role; the doubles use `Mox.defmock(..., for: [ports])`. The UUID
  cast shared by three use cases became `Infrastructure.PublicId.cast/1`, and
  the `member_id` type moved from the `WalletOpener` port to `Loyalty.Wallet`.
- Strengthened in step 5.10: the D13 type tags are checked per test module by
  parsing the code, not by counting text.
- Fixed in step 5.7: three input edge cases that answered `500` or a wrong
  status. Step 5.9 updated the outdated documentation.

**Reason.** The kept conventions are choices of the project owner that make the
code easy to navigate; the simplified ones only repeated wiring for each new
read.

**Consequences.**

- D20 still holds with the first persisted contexts.
- The member emails are public until authentication exists; step 5.9 records
  that decision for the authentication step.

## D22. Deploy the demo API to Fly.io with its database on Neon

**Context.** The challenge needs a public demo of the backend, with fictitious
data, before the points ledger exists. The React client will live in its own
repository. Fly.io's Free plan gives a personal organization `$5` of usage a
month, and usage above it bills the whole month. Fly's smallest Managed Postgres
plan costs `$4` a month.

**Decision.**

- The API runs on Fly.io as the app `loyalty-engine-api` in the `fra` region,
  Frankfurt, the one of the database, on one `shared-cpu-1x` machine with 512 MB
  that stops when idle. It started in `cdg`, Paris, until Fly stopped
  provisioning resources there in December 2026, as it had in `mad`, Madrid.
- The database is a Neon project, not Fly Managed Postgres, so the Fly allowance
  covers only the API. Production connects with TLS through the direct
  connection string, set as the `DATABASE_URL` secret.
- One release, `loyalty_engine_api`, holds both applications and is built by a
  `Dockerfile`. `LoyaltyEngine.Release.migrate/0` runs as Fly's release command
  before each new version starts.
- `PHX_HOST` sets the public host of generated URLs. The platform health check
  calls the readiness endpoint of D8.
- After the first manual deployment, the `quality` workflow deploys `main` once
  its checks pass (D15), with a Fly deploy token stored as a repository secret.
- The React client is served from a static host, not from Phoenix or Fly, and
  reaches the API through CORS (D9). The host is an assets-only Cloudflare
  Worker; its origin, public rather than secret, is the only one allowed and
  is set in the `[env]` section of `fly.toml` (#48).

**Reason.** Fly.io runs Phoenix releases with release commands and health
checks, and Neon's free plan keeps the demo within Fly's allowance. Serving the
client elsewhere keeps the endpoint free of static files (D10) and the client
independent of the API's cold starts.

**Consequences.**

- The first request after an idle period waits for the machine to start.
- The API and the database are of two providers, in the same city.
- Demo protections, such as rate limiting the member creation and warning that
  data is fictitious, are not part of this deployment yet.
- `LoyaltyEngine.Release` is verified by the deployment, not by the test suite,
  because the test database runs in the manual sandbox.

## D23. Define the use cases before the ledger model

**Context.** Section 6 builds the points ledger. The project aims at
multi-partner loyalty platforms, where partners run programs with their own
currencies and members collect points of several programs. The model of
accounts and entries depends on the operations it must support and on who
performs them, so step 6.1 defines them first in
[the use cases](USE_CASES.md).

**Decision.**

- The use cases are ordered by the domain knowledge each adds, core first:
  earn, balances and history, redeem, reversal, and reconciliation in section
  6, then partners, webhooks, expiration, exchange, settlement, and real-time
  updates.
- The model supports several partners and programs from the start, each
  program with its own currency. Section 6 runs with one demo program.
- A member is global to the platform and has one wallet, with one account per
  program. Partners refer to members by their own customer references.
- A reversal is a compensating transaction, and reversing an earn whose points
  were already spent is rejected, so a member account never becomes negative.
- An earn or a redemption can carry an optional external reference of the
  partner, separate from the idempotency key.
- The expiration rule, per earned lot or global, is left to step 13.1, and the
  model of section 6 must not prevent expiration per lot.

**Reason.** Deciding the operations first keeps the model driven by the domain
instead of by its tables. One wallet with an account per program keeps the
current member and wallet model, makes an exchange a movement inside one
wallet, and matches platforms where a person holds several loyalty currencies.
Running section 6 with one demo program delivers the core ledger sooner, while
program-scoped accounts avoid a migration when section 7 adds partners.

**Consequences.**

- Step 6.2 decides the double-entry model and the balance strategy from these
  use cases, and whether the wallet API of step 5.6 keeps listing several
  wallets per member.
- Section 7 must link partner customer references to global members, and decide
  which member data each partner sees.
- Global members make the email visible across partners unless section 7
  restricts it.

## D24. Keep a double-entry ledger with a balance projected on each account

**Context.** Step 6.2 decides the ledger model from
[the use cases](USE_CASES.md) and D23: several programs, each with its own
currency, global members with one wallet and one account per program, and
system accounts that represent the outside of the ledger. The brief allows a
balance derived from the history or a projection kept consistent in the same
transaction (section 4). The API lists members with their wallets and
balances, so a balance must be cheap to read for a whole page.

**Decision.**

- The `Loyalty` context owns four new tables: `programs`, `accounts`,
  `transactions`, and `entries`. They hold internal ids, which stay inside the
  context, and public ids for the API, as members and wallets do (D16, D19).
- A `programs` row has a name and a unique currency code. Section 6 runs with
  one demo program, created by a migration. Section 7 adds its partner.
- An account belongs to one program, and its currency is the program's. Its
  kind is `member`, for the account of a wallet in a program, or a system kind:
  `issuance`, `redemption`, and later `expiration`. A member account has a
  wallet; a system account has none, and a program has at most one of each
  system kind. A wallet has at most one account per program, opened on its
  first movement in that program.
- A transaction is one business operation: its type, `earn`, `redeem`, or
  `reversal`, its public id, the partner's optional external reference, the
  idempotency key of step 6.6, and, for a reversal, the transaction it
  reverses. It has one or more entries.
- An entry moves a non-zero signed amount, an integer, into or out of one
  account. The entries of a transaction sum to zero per currency. Step 6.7
  decides how the database enforces it.
- The balance is a projection: each account has a `balance` column that the
  adapter updates in the same database transaction as the entries it records.
  A check constraint keeps member balances at zero or above; system balances
  may be negative. Nothing else writes the column, and no endpoint edits a
  balance or an entry.
- Step 6.12 reconciles the projection: every balance equals the sum of its
  account's entries.
- The API replaces the wallet's `balance` attribute with an `accounts`
  relationship to a new JSON:API `accounts` resource, with its program,
  currency, and balance, which member and wallet documents can include. The
  accounts of a page of wallets are read with one query, as their wallets are
  (step 5.6). Step 6.13 implements it.
- A member still lists their wallets as a collection (step 5.6), which holds
  their one wallet.

**Reason.** A projection makes a balance one column read, also for a page of
members, and gives the non-negative rule to a check constraint that cannot be
bypassed. It also gives step 6.5 a row to lock. A derived balance would keep one
source of truth, but every read and every redemption would add up the
history. The reconciliation keeps the projection honest. Accounts per program
keep currencies apart, and the `programs` table avoids a migration of currency
codes when section 7 adds partners. An `accounts` resource follows the model,
instead of hiding several balances in one wallet attribute.

**Consequences.**

- `Wallet.balance`, virtual since D20, is removed when step 6.13 exposes the
  accounts, and so is the wallet's `balance` attribute in the API. The web
  client must show the accounts instead, in its points-ledger section.
- Every movement updates its accounts' balances, so concurrent movements on
  one account contend for its row. Step 6.5 decides the locking.
- Recording entries and updating balances is one adapter operation, so a use
  case cannot record one without the other.
- D27 revises this decision: only member accounts project their balance.
- An amount is a 64-bit integer.
- `account` takes its double-entry meaning, which clashes with the `Accounts`
  context of members (D19). Step 6.3 renames that context to `Members` before
  step 6.7 creates the `accounts` table.

## D25. Rename the Accounts context to Members

**Context.** D19 named the context that owns members `Accounts`, in the sense
of user accounts. D24 gives `account` its double-entry meaning: a balance in
one program's currency, in the `accounts` table of the `Loyalty` context. One
word would name two concepts.

**Decision.** Step 6.3 renames `LoyaltyEngine.Accounts` to
`LoyaltyEngine.Members`, with its folders, ports, use cases, adapter, Mox
double, configuration key, boundary, tests, and documentation. Behavior and the
API do not change. Earlier decisions keep the name they used at the time.

**Reason.** A context named after what it holds reads clearly next to
`Loyalty`, and `account` keeps the meaning the ledger needs.

**Consequences.**

- `account` and `accounts` refer only to ledger accounts from now on.
- The domain's entity is `LoyaltyEngine.Members.Member`, and the API keeps its
  own `LoyaltyEngineApi.Members` modules.
- Tests that only follow the rename keep their roadmap prefix: the prefix
  changes when a test's behavior or title changes, not for a mechanical rename.

## D26. Rename the Loyalty context to Ledger

**Context.** D19 named the context of the wallets `Loyalty`, which is also the
name of the whole domain. D24 gives it the double-entry ledger: programs,
accounts, transactions, and entries. Section 7 will give partners and their
programs a context of their own.

**Decision.** Step 6.4 renames `LoyaltyEngine.Loyalty` to
`LoyaltyEngine.Ledger`, with its folders, ports, use cases, adapter, Mox
double, configuration key, boundary, tests, and documentation, as D25 did for
`Members`. The wallet stays in it, as the holder of ledger accounts, so a
wallet, its movements, and their locks stay in one context (D19). Behavior and
the API do not change. Earlier decisions keep the name they used at the time.

**Reason.** A context named after the domain becomes the place for everything
that has no clear home. `Ledger` is the standard name of a double-entry record
and says what the context holds, next to `Members`.

**Consequences.**

- The planned `programs` table starts in `Ledger` with the demo program, and
  moves to the partners context when section 7 creates it.
- Tests that only follow the rename keep their roadmap prefix (D25).

## D27. Serialize debits with a conditional update and leave system balances unprojected

**Context.** Step 6.5 decides how concurrent movements keep balances
non-negative and the ledger consistent (rule 8), with the projected balances of
D24. Under D24, every earn of a program would also update its issuance
account, one row shared by all the program's members, and every redemption its
redemption account. Those movements would queue on one row per program, and
locking a member account and a system account in different orders could
deadlock. No business rule reads a system balance while operating: it may be
negative, and only reports and the reconciliation use it.

**Decision.**

- Only member accounts keep a projected `balance` column. The balance of a
  system account is the sum of its entries, computed when it is asked for,
  with an index on the entries' account. This revises D24.
- A debit of a member account is one conditional update:
  `balance = balance - amount` only where `balance >= amount`. When no row is
  updated, the operation returns `{:error, :insufficient_balance}` and the
  transaction rolls back. A credit updates the balance without a condition.
  The check constraint of D24 stays as a safety net.
- PostgreSQL's default isolation, read committed, is enough: the update locks
  the member account's row until the commit, and a concurrent update of the
  same row waits and then evaluates its condition on the committed balance. No
  `SELECT ... FOR UPDATE` and no serializable transactions are used.
- One operation of the ledger store adapter owns the database transaction and
  its locks: it inserts the transaction and its entries and updates the member
  balances. It is the only writer of the balances (D7, D19), and its port
  contract states this behavior.
- An operation that updates several member accounts, such as an exchange,
  updates them in ascending account id, so two operations never wait for each
  other in a cycle.
- A deadlock, a lock timeout, or any other unexpected database failure raises,
  as the other adapters do (D19), and the API answers `500`. The application
  does not retry: the client retries with its idempotency key (step 6.6).

**Reason.** A conditional update checks and applies the debit in one statement,
so no read-then-write race exists, and it locks only the member's own row:
concurrent operations wait only for operations on the same account, which is
the case that must be serialized. Leaving system balances unprojected removes
the shared rows of each program, and with them the queue and the lock-order
risk, at the cost of a sum when a report or the reconciliation asks for one,
which needs exact sums anyway.

**Consequences.**

- Earns of different members of one program run in parallel.
- Step 6.7 creates the `balance` column only for member accounts, with the
  check constraint, and the index on the entries' account.
- If a report needs system balances faster than a sum, a job can materialize
  them asynchronously, accepting a delay, in section 8 with durable jobs. It
  must not skip entries whose transactions commit out of id order, for example
  by processing only entries older than a margin or by marking processed
  entries.
- Step 6.11 verifies concurrent redemptions, and step 6.12 reconciles member
  balances with their entries.
- Since step 8.12 the rules of which entries a movement or a reversal
  records, and which member balances it changes, are pure functions of the
  domain, `Ledger.DoubleEntry`, tested without a database; `LedgerStore`
  keeps the database transaction, the conditional debit, and the locks.

## D28. Require an idempotency key on every points movement and keep it forever

**Context.** Step 6.6 decides how a retry applies a movement at most once
(rule 7). Partners call the API over unreliable networks and retry, and a
duplicated earn or redemption moves points twice. D27 already relies on the
client retrying with its key after an unexpected failure.

**Decision.**

- Every request that moves points, earn, redeem, and reversal, must send the
  `Idempotency-Key` header, the name of the IETF draft. Without it, the API
  answers `400` with the code `idempotency_key_missing`. Its value is 1 to 255
  printable ASCII characters; otherwise the code is `invalid_idempotency_key`.
  Clients should send a new UUID per intent and reuse it on its retries.
- The key is stored in its transaction, with a fingerprint of the request: a
  SHA-256 hash of the operation type and its parameters, such as the wallet,
  the program, the amount, the external reference, or the reversed
  transaction. A unique index on the key makes it usable once. Keys are kept
  forever, as the immutable transactions are, so no table or job expires them.
- In section 6, with one demo partner, keys are unique across the ledger.
  Section 7 scopes them to the partner, with a unique index on the partner and
  the key.
- A repeated key with the same fingerprint returns the original transaction
  with the same status, `201`, and the same `Location`, so a client cannot tell
  a retry from the first attempt and applies nothing twice. A repeated key with
  another fingerprint answers `422` with the code `idempotency_key_reused`.
- The ledger store operation of D27 inserts the transaction first, with
  `ON CONFLICT DO NOTHING` on the key. A concurrent request with the same key
  waits for the first to commit or roll back; when no row is inserted, the
  operation reads the stored transaction and compares fingerprints, and
  touches no balance.
- An operation that fails, such as a redemption with an insufficient balance,
  records nothing, so a retry with its key runs it again against the current
  balance.
- `Idempotency-Key` joins the headers that allowed origins may send (D9).

**Reason.** A required key makes every movement safe to retry, which a
points API for partners needs, and it is the client's only recovery from the
unexpected failures of D27. Keeping the key in its transaction reuses the
ledger's immutability and unique index instead of a second store with
expiry. Answering a retry exactly as the first attempt is what clients
expect from an idempotent request, and the fingerprint catches a key reused for
another operation.

**Consequences.**

- The API's `Idempotency-Key` header is allowed in CORS since step 6.6, with a
  test.
- Step 6.7 adds the `idempotency_key` and `request_fingerprint` columns and the
  unique index, and steps 6.8 to 6.10 implement the semantics for earn,
  redeem, and reversal. Step 6.11 verifies retries, including concurrent ones.
- A replayed response renders the original transaction; the balances it shows,
  if any, are the current ones. Step 6.13 defines the documents.
- Member creation is not covered: a repeated email is already rejected.

## D29. Enforce the ledger's invariants in both the changesets and the database

**Context.** Step 6.7 creates the ledger's tables. Some invariants span rows,
such as entries that sum to zero per currency, or forbid changes, such as the
immutability of transactions and entries. A changeset only sees what the
domain writes through it, and a check constraint only sees one row.

**Decision.**

- Every invariant is enforced by the database. Single-row rules are check
  constraints, foreign keys, and unique indexes, including partial indexes for
  one member account per wallet and program and one system account per program
  and kind.
- Rules across rows or against changes are PL/pgSQL triggers. Deferred
  constraint triggers on `transactions` and `entries` check at commit that a
  transaction has entries and that they sum to zero per currency.
  `BEFORE UPDATE OR DELETE` and `BEFORE TRUNCATE` triggers reject any change to
  transactions and entries, with the error code `restrict_violation`.
- `Ledger.Transaction.record_changeset/1` and `Ledger.Entry.record_changeset/2`
  check the same rules first, with errors per field, and turn unique and
  foreign key violations into changeset errors.
- An entry stores no currency: its currency is its account's program
  currency. The changeset receives it as a virtual field, so it can check the
  balance per currency before writing.
- A migration creates the demo program, `DEMO`, with its `issuance` and
  `redemption` accounts, so every environment has it.

**Reason.** A ledger must stay balanced and immutable whoever writes to it:
a data migration, a script, or a future code path that skips the changesets.
The database is the source of truth (rule 9 of the brief), and the changesets
give clear errors in the normal path. Deriving the currency avoids a copy that
could disagree with its account.

**Consequences.**

- The triggers are SQL inside the migrations, outside Elixir; the integration
  tests in `Ledger.TablesTest` document and verify them.
- Tests check deferred triggers with `SET CONSTRAINTS ALL IMMEDIATE`, because
  the sandbox never commits.
- Settlement accounts in a currency of no points program, in section 14, may
  need the currency on the account instead of its program.
- The RM6 review found that a later database transaction could still insert a
  balanced pair of entries into a committed transaction, which the balance
  trigger accepted. Since step 6.15, a trigger notes each inserted transaction
  id in a setting local to the database transaction, `ledger.new_transactions`,
  and `entries_with_new_transaction` rejects an entry whose transaction is not
  noted, with `restrict_violation`. PostgreSQL discards the setting at the end
  of the database transaction and on a rollback to a savepoint, so it works
  inside the test sandbox, unlike a comparison of `xmin`, which savepoints
  change. A writer that sets the setting by hand bypasses the rule on purpose,
  as one that disables the triggers does.
- Step 11.5 made one exception, in its migration: to delete the API keys
  without a creator with everything they did (D52), it disabled
  `transactions_immutable`, `entries_immutable`, and `attempts_append_only`
  for that deletion only, within the migration's transaction, and enabled
  them again. It took from each member account's `balance` the entries it
  deleted, so the balance stays the sum of the entries that remain, and it
  stops without changing anything if a balance would become negative, because
  the points were already spent. Every remaining transaction still balances.
  The deletion cannot be undone.

## D30. Earn through one store operation with a domain fingerprint

**Context.** Step 6.8 implements the earn of use case 1 with the concurrency
of D27 and the idempotency of D28. Ecto cannot insert a transaction with its
entries under `ON CONFLICT DO NOTHING`: on a conflict it tries to insert the
entries without a transaction id.

**Decision.**

- `Ledger.earn_points/1` takes the wallet's public id, the program's currency,
  the amount, the idempotency key, and an optional external reference. Until
  section 7 gives programs an API, a program is identified by its unique
  currency code, such as `DEMO`.
- `Ledger.EarnRequest` validates the request, with one error code per field as
  members do, and adds its fingerprint. The fingerprint is a SHA-256 hash of
  the operation type and every parameter except the key, each prefixed by its
  byte size, so it does not depend on Erlang's term encoding, which can change
  between releases, while fingerprints are kept forever. A wallet id is
  lowercased first, so its case does not change the fingerprint.
- The `PointsEarner` port has one operation, `earn/1`, implemented by the
  `LedgerStore` adapter, configured as `ledger_store`. In one database
  transaction it finds the wallet and the program's issuance account, opens
  the member account with `ON CONFLICT DO NOTHING` on its unique index, inserts
  the transaction row alone with `ON CONFLICT DO NOTHING` on the key, and only
  when it was inserted inserts the entries and adds the amount to the member
  balance. When the key exists, it compares fingerprints and writes nothing.
- An earn credits the member balance without a condition: only debits need the
  conditional update of D27.
- The errors are `{:invalid, errors}`, `:wallet_not_found`,
  `:program_not_found`, and `:idempotency_key_reused`. A program without an
  issuance account is a broken setup and raises.

**Reason.** Validating and fingerprinting in the domain keeps the rules out of
the adapter and makes them testable without a database, while the adapter owns
everything that must be atomic. Inserting the transaction row before its
entries is what lets the database settle concurrent requests with the same
key, as D28 requires.

**Consequences.**

- The API of step 6.13 maps these results to responses; until then the earn is
  available only through the domain.
- Redemptions and reversals of steps 6.9 and 6.10 add their own operations to
  the same adapter and reuse its recording of transactions.
- Step 6.11 verifies concurrent retries with the same key against PostgreSQL.

## D31. Redeem through the same store operation as the earn

**Context.** Step 6.9 implements the redemption of use case 3, with the
conditional debit of D27 and the idempotency of D28. It takes the same
parameters as the earn of D30 and records the same shape of transaction, in
the opposite direction.

**Decision.**

- `Ledger.redeem_points/1` takes the same attributes as `earn_points/1`, and
  returns, besides the earn's errors, `{:error, :insufficient_balance}`.
- `EarnRequest` becomes `MovementRequest`, with a `type` of `:earn` or
  `:redeem`. The type is part of the fingerprint, so an earn and a redemption
  with the same parameters never match. `MovementRequest.parse/2` validates a
  request for both use cases, including the wallet id that is not a UUID.
- A new `PointsRedeemer` port, also implemented by `LedgerStore`, offers
  `redeem/1`. The adapter records both movements with one function: it differs
  only in the system account, `issuance` or `redemption`, the sign of the
  entries, and the balance change.
- A redemption debits with
  `UPDATE accounts SET balance = balance - amount WHERE id = ? AND balance >= amount`.
  When no row is updated, the operation returns
  `{:error, :insufficient_balance}` and `Repo.transact/1` rolls back the
  transaction, its entries, and any account it opened.
- A redemption opens the member account when it is missing, as the earn does,
  so the idempotency key is checked before the balance: a reused key is
  reported as reused even in a program where the member has no points. The
  account then has a zero balance, the debit fails, and the rollback removes
  it.

**Reason.** One recording path for both movements keeps the atomicity and the
idempotency in one place, which the reversals of step 6.10 can reuse. Checking
the key before the balance keeps the answer to a retry independent of the
balance at the time of the retry.

**Consequences.**

- A retry of a redemption whose balance has since been spent still returns the
  original transaction, because the key is found before the debit.
- Step 6.11 verifies concurrent redemptions of the same account against
  PostgreSQL.
- Step 6.13 maps `insufficient_balance` to an API error.

## D32. Reverse with a compensating transaction and a catalog of reasons

**Context.** Step 6.10 implements the reversal of use case 4: a partner or an
operator cancels an earn or a redemption. The use case asks for a reason,
which the tables of step 6.7 did not store, and reasons will grow over time.

**Decision.**

- A `reversal_reasons` table is the catalog of reasons, keyed by a code of
  lowercase letters and underscores, with a name. A migration creates five:
  `refund`, `reward_not_delivered`, `correction`, `fraud`, and `other`.
  Reasons are added by migrations and never renamed or deleted, because
  immutable transactions refer to them forever.
- `transactions.reason` refers to a code with a foreign key. A check requires
  it on a reversal and forbids it on any other transaction, and
  `Transaction.record_changeset/1` checks the same. The partner's free-form
  detail goes in the optional external reference, so the ledger stores no
  free text that could hold personal data forever.
- `Ledger.reverse_transaction/1` takes the original's public id, the reason,
  the idempotency key, and an optional external reference.
  `Ledger.ReversalRequest` validates them and fingerprints them, sharing the
  error codes and the fingerprint encoding with `MovementRequest` in
  `Ledger.RequestFields`.
- A new `TransactionReverser` port, implemented by `LedgerStore`, offers
  `reverse/1`. In one database transaction it checks the reason, loads the
  original with its entries, and rejects a reversal of a reversal. It inserts
  the reversal row with `ON CONFLICT DO NOTHING` and no target, which covers
  both the key and the unique reversed transaction: when no row is inserted, a
  stored transaction with the key is a retry, compared by fingerprint, and no
  transaction with the key means the original is already reversed.
- The reversal's entries are the original's with opposite signs, and each
  member account among them changes its balance in ascending account id: a
  credit, or the conditional debit of D27. Reversing an earn whose points were
  already spent therefore returns `{:error, :insufficient_balance}` and stores
  nothing, as use case 4 decided.
- The errors are `{:invalid, errors}`, `:transaction_not_found`,
  `:unknown_reason`, `:not_reversible`, `:already_reversed`,
  `:idempotency_key_reused`, and `:insufficient_balance`.

**Reason.** A catalog keeps reasons consistent across partners, usable in
reports, and safe to store forever, and a table lets an operator or a partner
manage them later without changing the transactions. Reusing the store's
recording path keeps the atomicity, the idempotency, and the lock order of
earns and redemptions.

**Consequences.**

- Adding a reason is a migration that inserts a row. If section 7 lets
  partners or operators define their own reasons, the catalog gains an owner
  and an API; the existing codes stay valid.
- Reversing an exchange of section 14, with entries in two member accounts,
  already works through the ascending lock order.
- Step 6.13 exposes the reversal and the catalog of reasons through the API.
- Step 6.18, from the RM6 review, loads the original's entries with their
  accounts and programs, and derives the reversal's currencies and member
  balance changes from them, without querying programs or accounts again. The
  balance changes of every operation are known before recording, so the store
  passes them as a list, and it loads a stored transaction's graph only when a
  retry's fingerprint matches.

## D33. Verify concurrency with committed transactions outside the sandbox

**Context.** Step 6.11 verifies rules 6 to 9 of the brief against PostgreSQL:
retries, partial failures, and concurrent redemptions. Inside the Ecto sandbox
every test shares one transaction that never commits, so concurrent requests
would not wait on each other's locks or unique indexes, and a rollback would
not be observable as it is in production.

**Decision.**

- `LedgerStoreConcurrencyTest` runs each operation through
  `Ecto.Adapters.SQL.Sandbox.unboxed_run/2`, on a connection of its own that
  commits for real. The test module is `async: false`.
- Concurrent operations run as tasks that each check out a connection, report
  that they are ready, and wait for one signal, so their transactions overlap.
- Each test creates its own member, wallet, and program, with a unique
  currency, and counts only rows of that program, so leftovers of another run
  never affect it.
- The cleanup deletes the committed rows in one transaction with
  `SET LOCAL session_replication_role = replica`, which turns off the
  immutability triggers of D29 for that transaction only. It needs a superuser,
  which the test database user is locally and in CI.

**Reason.** Only committed transactions on separate connections show the
behaviour that D27 and D28 rely on: the row lock of the conditional debit, the
wait on the unique index of the idempotency key, and the rollback of a failed
operation. Unique data per test avoids truncating tables that the migrations
seed, such as the demo program.

**Consequences.**

- The tests check that concurrent redemptions never overdraw, concurrent first
  earns open one account, concurrent and sequential retries apply a movement
  once, a key reused for other amounts applies one request, concurrent
  reversals reverse once, and a failed redemption or reversal commits nothing.
- A cleanup that fails leaves rows behind in the test database; the next runs
  are unaffected, because each uses a new currency.
- A test database user without superuser rights would need another cleanup,
  such as a dedicated database recreated per run.

## D34. Reconcile the ledger with two read-only queries

**Context.** Step 6.12 implements use case 5: an operator or a job checks that
the ledger is consistent. The member balances are a projection of the entries
(D27), and the deferred triggers of D29 check every transaction at commit, but
a script, a manual fix, or a bug could still leave a projection behind or a
ledger unbalanced.

**Decision.**

- `Ledger.reconcile/0` returns `{:ok, discrepancies}`, an empty list when the
  ledger reconciles. It goes through the `LedgerReconciler` port, implemented
  by `LedgerStore`, and never corrects anything.
- One query sums the entries of every transaction per currency, the currency
  being the program's of each entry's account, and reports each nonzero sum as
  an `:unbalanced_transaction`.
- Another compares every member account's stored balance with the sum of its
  entries, and reports each difference as a `:balance_mismatch`.
- A `Ledger.Discrepancy` names the kind, the public id of the transaction or
  account, the currency, the expected value, and the actual one.
- Until a scheduled job exists, an operator runs it on the deployed release
  with `fly ssh console`, as `docs/DEPLOYMENT.md` explains.

**Reason.** These two checks cover the invariants that the database does not
enforce row by row. A negative member balance is impossible because of the
check `accounts_balance_not_negative`, and the entries of a currency sum to
zero whenever every transaction does, so checking them again adds nothing.
Public ids let an operator find each discrepancy through the API.

**Consequences.**

- Each query reads its own snapshot. A movement that commits between the two
  queries can make them disagree with each other, but never reports a false
  discrepancy, because each check compares rows of one snapshot.
- The check scans the whole ledger. When it grows, the reconciliation can be
  limited to transactions since the last clean run, or run on a replica.
- Section 10 adds scheduled jobs, which can run the reconciliation and alert on
  discrepancies; step 15.2 can expose its result as a metric.
- A correction, if ever needed, would be a separate and explicit operation
  run by an operator after investigating, not part of the check: rebuilding a
  member balance from its entries, or recording a compensating transaction
  with the reason `correction` for an unbalanced one. It is not on the
  roadmap, and may never be built.

## D35. Expose the ledger through action routes that create transactions

**Context.** Step 6.13 exposes earn, redemption, and reversal through the API.
Since D17 the API creates resources with `POST` on their collection, and a
wallet still had a `balance` attribute that was always `0`, while D24 decided
to expose the balances as `accounts` resources.

**Decision.**

- The three operations are action routes, which name the business operation:
  `POST /api/wallets/:id/earn`, `POST /api/wallets/:id/redeem`, and
  `POST /api/transactions/:id/reversal`. Reads stay resources:
  `GET /api/transactions/:id` and `GET /api/wallets/:id`.
- Every action takes a JSON:API document of type `transactions`, as
  `POST /api/members` does: `currency`, `amount`, and `externalReference` for a
  movement; `reason` and `externalReference` for a reversal. A document of
  another type gets `409`, and a client-generated `id`, `403`.
- Every action answers `201` with a `transactions` resource and
  `Location: /api/transactions/:id`, also for a retry with the same key and
  request (D28). The operation is the `kind` attribute, because JSON:API
  reserves `type`. The entries are an attribute, each with its account's
  public id, currency, and amount. The `accounts` relationship identifies the
  member accounts touched, included with their current balance, and a reversal
  has a `reverses` relationship.
- Attribute names with several words are camelCase, as JSON:API recommends.
- A wallet has an `accounts` relationship instead of `balance`: one `accounts`
  resource per program, with `currency`, `balance`, and a `wallet`
  relationship, included in wallet and member documents. Accounts have no
  endpoint of their own.
- The `Idempotency-Key` header is read by the controller. Without it, the
  answer is `400` `idempotency_key_missing`; with an invalid value, `400`
  `invalid_idempotency_key`; repeated, `400` `bad_request`. These errors point
  to the header with `source.header`, as JSON:API 1.1 allows.

| Domain result | Status and `code` |
| --- | --- |
| `{:error, {:invalid, errors}}` | `422`, one error per attribute with `source.pointer`, such as `too_large` for an amount above the cap of D36 |
| `{:error, :program_not_found}` | `422` `unknown_currency` on `/data/attributes/currency` |
| `{:error, :unknown_reason}` | `422` `unknown_reason` on `/data/attributes/reason` |
| `{:error, :idempotency_key_reused}` | `422` `idempotency_key_reused` |
| `{:error, :insufficient_balance}` | `422` `insufficient_balance` |
| `{:error, :already_reversed}` | `422` `already_reversed` |
| `{:error, :not_reversible}` | `422` `not_reversible` |
| `{:error, :wallet_not_found}`, `{:error, :transaction_not_found}` | `404` `not_found` |

**Reason.** An action route tells a partner what it does without reading the
body, and each action has its own rules and errors. Returning one
`transactions` resource from every action keeps a single document for the
ledger, the `Location` that D28 replays, and one read endpoint. The accounts
replace a balance that could only be one number, while a wallet holds one
balance per program.

**Consequences.**

- `Ledger.fetch_transaction/1` and the `TransactionFetcher` port were added,
  and the ledger store returns every transaction with its entries, their
  accounts, programs, and wallets, and the reversed transaction loaded.
- The wallet store loads every wallet's accounts with their program, so
  listing members or wallets costs one more query per request.
- The transaction history of a wallet moved to step 6.14, which added
  `GET /api/wallets/:id/transactions`: the wallet's `transactions` resources,
  newest first by insertion time and id, paginated as D18 decides, with the
  member accounts they touch included once each. `Ledger.list_transactions/2`
  and the `TransactionLister` port serve it, and an unknown wallet gets `404`.
- Section 7 restricts the actions to the partner's own programs.

## D36. Cap the amount of a movement with a business limit

**Context.** The RM6 review found that a movement accepted any positive
integer, while amounts and balances are PostgreSQL `bigint`s: an earn of 2^63
failed on insert with a `500`, and large earns could overflow a balance. A
conditional credit that checks the room left in the balance was also
proposed.

**Decision.**

- An earn or a redemption has at most `MovementRequest.max_amount/0`,
  1,000,000,000 points, exposed as `Ledger.max_amount/0`. A larger amount is
  the field error `too_large`, `422` on `/data/attributes/amount` in the API,
  and nothing is stored.
- Credits stay unconditional, as D30 decided.

**Reason.** One validation removes the `500` and keeps the write path of D27
unchanged. With this cap, overflowing a balance needs about 9.2 billion
maximal earns on one account, which no program of this project approaches; a
guard in the credit would add an SQL condition and an error for a case that
cannot happen in practice.

**Consequences.**

- A reversal moves at most the amount of its original, so it stays under the
  cap.
- A program that needs larger movements changes the cap, a business value,
  with a decision.
- Step 6.17, from the same review, aligned the other request fields with the
  database: the external reference counts code points, as `char_length` does
  and D21 decided for member names, and the currency, the reason, and the
  external reference reject NUL characters, which PostgreSQL text cannot
  store and which would fingerprint like a missing reference. Both are field
  errors, `too_long` and `invalid_format`. The fingerprint encoding of D30 is
  unchanged, so stored fingerprints still replay.
- Step 6.22 rejects NUL characters in the member's name and email in the same
  way, as `invalid_format`, so `POST /api/members` answers `422` instead of
  failing on insert with a `500`.

## D37. Group the Ledger use cases and ports by capability

**Context.** By step 6.14 the Ledger had ten use cases and nine ports in two
flat folders, mixing wallet management, points movements, transaction queries,
and the reconciliation. The RM6 review proposed grouping them so that the
folders show what the context does.

**Decision.**

- The Ledger keeps the layer folders of every context, `use_cases/` and
  `ports/`, and groups each of them in the same capability subfolders:
  `wallets/`, `movements/`, `transactions/`, and `reconciliation/`.
- The module names follow the folders, as
  `Ledger.UseCases.Movements.EarnPoints` and
  `Ledger.Ports.Movements.PointsEarner`.
- `movements/` holds the operations that change balances: earn, redeem, and
  reverse. `transactions/` holds the reads of the history, and
  `reconciliation/` the audit of balances against entries, which reads both
  wallets and transactions.

**Reason.** The same folder names in both layers keep a use case and its port
side by side in the tree, and the layer folders keep the layout of D7 that
the other contexts share. A folder per capability with both layers inside was
considered, but it would split the layers that every context shows at its
root.

**Consequences.**

- The facade, the adapters, and the Mox doubles only change aliases; the
  public API of `Ledger` is unchanged.
- The move is mechanical, so the tests keep their prefixes (D25).
- Members and Health stay flat: a context groups by capability once it has
  several.

## D38. Configure one adapter key and one Mox double per port

**Context.** Since step 5.8 (D21), Members and Ledger had one configuration key
and one Mox double per adapter, such as `ledger_store` and `LedgerStoreMock`,
each serving several ports. A use case typed its adapter by its port but read
it under the adapter's role, so moving one port to another adapter, such as a
read replica or an external service, meant editing use cases, and a use case's
test prepared a double that also answered other ports.

**Decision.**

- Every port has its own configuration key, its name in snake case, such as
  `points_earner` or `member_registrar`, under its context. Today several keys
  point to the same Ecto adapter.
- Every port has its own Mox double, `<Context>.<Port>Mock`, such as
  `LoyaltyEngine.Ledger.PointsEarnerMock`. `LoyaltyEngine.PortDoubles`, in the
  domain test support, lists the ports and defines their doubles.
- `PortDoubles.stub_with_adapter/1` stubs the doubles of every port an adapter
  implements with it, for tests that use the real adapter.

**Reason.** The separation of each use case from the others, and a port that
changes adapter in the configuration without touching code (open/closed),
weigh more than the shorter configuration of D21. A use case's test names only
the double of its port.

**Consequences.**

- `config/config.exs` lists 12 keys for Members and Ledger instead of 3, and
  `config/test.exs` 12 doubles; Health already had one port and one key.
- The tests only renamed their doubles, so they keep their prefixes (D25).
- The coverage gate ignores the doubles by name instead of listing them.

## D39. Keep a requests file for every use case

**Context.** D14 kept one `.http` file per controller. As the ledger grew,
`transactions.http` mixed earn, redeem, reversal, and two reads, some
scenarios were missing, and every file needed ids copied by hand from another
one before it ran.

**Decision.**

- `apps/loyalty_engine_api/requests/` has one `.http` file per use case with
  an endpoint, named after the use case, in folders that follow the domain
  (D37): `health/`, `members/`, and `ledger/{wallets,movements,transactions}/`.
- Each file holds every scenario of its use case, with the expected result in
  a comment. It starts by creating what it needs, such as a member and an
  earn, and later requests read those responses by name, so it runs from top
  to bottom on its own. Emails and idempotency keys derive from new ids, so a
  file can run again against the same database.
- The files are written for httpyac, which runs them in VS Code and from a
  terminal. Its `??` assertions check the status and the error codes that each
  comment expects, so a terminal run checks a local server or the deployed
  API. `requests/README.md` lists the files and the use cases without an
  endpoint.
- The API's conventions test checks that every route of the router is
  requested by some file, so a new endpoint cannot miss its requests.
- `http-client.env.json`, at the repository root, holds the `local` and
  `prod` environments, which httpyac lists in VS Code and takes with `--env`.

**Reason.** One file per scenario would repeat the setup in every file,
because a request can only read the responses of its own file. One file per
use case keeps the scenarios of an operation together, and the folders find
them as the domain does. The VS Code REST Client reads responses with another
syntax and has no terminal runner, so its files could only be checked by
hand; httpyac checks them in one command.

**Consequences.**

- The VS Code REST Client and the JetBrains HTTP client no longer run the
  files that chain requests; the workspace recommends the httpyac extension.
- `OpenWallet`, `ListWalletsByMembers`, and `ReconcileLedger` have no file:
  the first two run inside other use cases, and the last has no endpoint (D34).

## D40. Describe the API with a generated OpenAPI document

**Status.** Accepted in step 6.25.

**Context.** The contract of the API lived only in the code, the tests, and
the request files. The web client had no formal description to read or to
generate types from, and the wallet change of step 6.13 reached production
without it noticing.

**Decision.** Describe the API with an OpenAPI 3 document generated from the
code with `open_api_spex`:

- Each controller declares its operations with `OpenApiSpex.ControllerSpecs`,
  and each capability keeps its schemas in `open_api.ex`, so the file name
  says what they describe. `JsonApi.OpenApiSchema` builds the JSON:API
  envelopes, so the schemas only state attributes and relationships. Objects
  set `additionalProperties: false`, so a response with an undocumented
  member fails its schema.
- The HTTP tests check every controller response against the schema of its
  operation and status with `assert_operation_response`, so the document is
  tested, not only written.
- `GET /api/openapi` serves the document and `GET /api/docs` a Scalar page,
  also in production, since the demo API is public. Scalar was chosen over
  Swagger UI and Redoc for its reference layout with a request client. The
  page loads Scalar from a CDN pinned to its major version, so the
  application serves no assets. Since step 6.27 the page mounts Scalar on an
  element whose id is not `api-reference`: the script also mounts itself,
  without configuration, on that id, and that second, empty instance stayed
  on its loading skeleton above the real reference.
- `mix openapi.export` writes the document to
  `apps/loyalty_engine_api/openapi.json`, which is committed so clients can
  read it without the server, and `mix quality` fails when it is out of date,
  with the library's own `--check` option.

**Consequences.**

- Request validation stays in `Params` and the domain's requests.
  `OpenApiSpex.Plug.CastAndValidate` is not used, because it would duplicate
  their rules and answer with other error codes.
- Every new endpoint or status needs its operation and schema, or its HTTP
  tests fail, and a regenerated `openapi.json`, or `mix quality` fails.
- The web client can generate its types from `openapi.json` in a later step.
- `/api/docs` is a browser page outside the `api` pipeline, so it accepts any
  `Accept` header and answers HTML.

## D41. Run the request files against a throwaway server

**Status.** Accepted in step 6.26.

**Context.** The request files of D39 check every use case with httpyac
assertions, but only when someone runs them against a running server. Run
against the developer's server on port 4000, they leave members and ledger
movements in the development database, which the append-only ledger cannot
clean up. A change could also break a scenario that ExUnit does not see, such
as the real HTTP stack, and still merge.

**Decision.**

- `mix requests` is the single way to run them all. The alias runs the
  script `bin/requests`, which manages the server process better than Mix,
  passes it its arguments, and keeps its exit status. The script drops,
  creates, and migrates a database of its own, `loyalty_engine_requests`,
  starts the development server on port 4100 against it through
  `DEV_DATABASE` and `PORT`, waits for `GET /api/health`, runs httpyac with
  the `requests` environment, and then stops the server and drops the
  database, whether the requests pass or fail. It refuses to start when its
  port is in use.
- httpyac is pinned in the script, so a new release cannot change the results.
- The `requests` job of CI runs the same script on every pull request and push
  to `main`. It is required to merge, next to `quality`, and the deployment
  waits for both.
- The key scenarios assert their bodies too: the balances after an earn, a
  redemption, and a reversal, the same transaction for a retry with the same
  key, and the `Location` header.
- The requests do not run against production after a deployment, because
  their `POST` requests write to the demo database. The `prod` environment is
  for manual checks.

**Consequences.**

- Assistants and developers run the requests with `mix requests`, never
  against the development server, whose database stays as the developer left
  it. The `local` environment remains for manual requests from the editor.
- Each pull request spends about a minute more in CI, in parallel with
  `quality`.
- The unavailable database scenario of `check_readiness.http` still needs
  PostgreSQL stopped by hand, and has no assertion.

## D42. Sign people in with magic links and partner systems with API keys

**Status.** Accepted in step 7.2; implemented by steps 7.3 to 7.10; amended
in step 11.4.

**Context.** The demo API is public: anyone can register members and move
points, and the web client is behind Cloudflare Access because it has no
sign-in. Section 7 turns the single demo partner into partners with their own
programs, people, and systems, and the web client into one app with a
section per role (step 6.1 planned a separate app and sign-in per audience).
`tolbier.com` (step 7.1) lets the app and the API share one site, so a
session can live in an `HttpOnly` cookie.

**Decision.**

- **Actors and roles.** People have one identity, a user, identified by a
  verified email, with roles: `operator` for platform staff, `partner_user`
  for the staff of one partner, through a link to that partner, and `member`
  for a person linked to a global member. One user can hold several roles.
  Partner systems are not users: they authenticate with the partner's API
  keys.
- **Sign-in.** Only magic links, with no passwords. A user asks for a link
  by email; the API stores the hash of a random single-use token that expires
  after 15 minutes and emails the link. The answer is the same whether the
  email exists or not, and requests are rate limited by email and by IP.
  The code starts from `phx.gen.auth`, generated into the project and adapted
  from HTML pages to JSON:API endpoints, keeping its `users` and
  `users_tokens` tables, hashed tokens, and tests. No external identity
  provider and no JWT: sessions are rows that can be revoked.
- **Sessions and tokens.**
  - A verified link creates a session token, sent in an `HttpOnly`, `Secure`,
    `SameSite=Lax` cookie for `api.loyalty-engine.tolbier.com`, which the app
    sends with credentials from `app.loyalty-engine.tolbier.com`. Sessions
    last 60 days, and signing out deletes them.
  - Cookie-authenticated requests that change state need a CSRF token, which
    the app reads from the API, on top of `SameSite` and the CORS list of
    allowed origins, since other subdomains of `tolbier.com` share the site.
  - Tools such as httpyac, `curl`, and `mix requests` use personal tokens in
    `Authorization: Bearer`, which need no CSRF token.
  - Since step 11.4 a personal token expires: a token forgotten in a tool's
    file, or leaked, otherwise kept its user's rights, an operator's
    included, until revoked. `POST /me/tokens` takes an optional
    `expiresInDays`, from 1 to `PERSONAL_TOKEN_MAX_VALIDITY_DAYS`, 30 by
    default; without it the token lasts `PERSONAL_TOKEN_VALIDITY_HOURS`, 24
    by default (D70). Other values answer `422` `out_of_range`, a JSON
    string included. `users_tokens.expires_at` keeps the expiry, required
    exactly for personal tokens; an expired token answers `401` and stays
    listed, with its `expiresAt`, until revoked. The tokens made before step
    11.4 expired 24 hours after its migration. `GET /api/v1/settings`
    publishes both values (D71), and the OpenAPI document states the
    defaults, since it is built at compile time.
  - `GET /api/v1/me` returns the current user and their roles, so the app
    shows the sections those roles allow.
- **API keys.** A partner user creates and revokes the partner's keys. A key
  has the form `le_live_<id>_<secret>` and is sent in
  `Authorization: Bearer`: the id finds the key, the database stores only a
  SHA-256 hash of the secret, compared in constant time, and the secret is
  shown once. A partner can have several keys, each revocable and with the
  date of its last use. A key acts as its partner with the rights of a
  partner user, except managing keys and users.
- **Scope.** Every partner operation is scoped to the partner of the user or
  the key: its programs, their system accounts, and the accounts of its
  customers. A program of another partner answers as not found. Operators
  reach every partner through their own endpoints (step 7.10).
- **Onboarding.** Users are not created by signing up. The first operator is
  created with a Mix task (step 7.5). An operator creates a partner and its
  first partner user, who receives an invitation email with a magic link; a
  partner user then invites colleagues, creates the partner's programs and
  keys, and enrols its customers (steps 7.6 to 7.8). Whether enrolling a
  customer also emails them is decided in step 7.7.
- **Customers and members.** A member is global to the platform. A partner
  enrols a customer with its own customer reference, unique per partner, and
  an email. The enrolment links to the global member whose verified email
  matches, or creates one whose email is verified when that person first
  signs in. The partner's member registration of section 5 becomes this
  enrolment (step 7.7).
- **Visibility.** A partner sees only what it gave in its enrolments, the
  customer reference and the email, and the accounts of its programs. It never
  sees a member's global email (which step 11.1 amends in D46), other partners'
  enrolments, or accounts in their programs. Operators see the global identity.
  Members see their own data from section 9, which decides how they link
  enrolments made with another email.
- **Versioning.** Resource endpoints move under `/api/v1` (step 7.3). The
  health check stays at `/api/health`, where Fly.io probes it, and
  `/api/openapi` and `/api/docs` stay unversioned and describe the current
  version. A breaking change would add `/api/v2` next to it.
- **Email.** Swoosh sends the sign-in emails: its local mailbox in
  development, its test adapter in the tests, and Resend in production, from
  a sending subdomain of `tolbier.com` verified with SPF and DKIM records in
  Cloudflare, with its key as a Fly.io secret. Step 7.5 configures it.
- **Cloudflare Access** keeps protecting the web client while sign-in and
  authorization are built, and is removed only when the public demo opens
  (section 16 and the web client's step 14.1).

**Reason.** Magic links avoid storing passwords and need one flow for every
role, including members enrolled by a partner who never chose a password.
`phx.gen.auth` provides reviewed token handling while the project still owns
and tests its code, which a portfolio should show. Revocable database sessions
fit a demo better than JWTs, and a key with a lookup id avoids comparing a
secret against every stored hash.

**Consequences.**

- Every endpoint except the health check and the API reference requires a
  session, a personal token, or an API key from step 7.9, and the OpenAPI
  document gains security schemes for the cookie and the bearer tokens.
- `mix requests` seeds a user, a partner, and an API key, and the request
  files send their tokens.
- The member emails stop being public, closing what D21 left open.
- Sign-in depends on email delivery; losing the domain or the provider's
  account blocks it.
- Since step 11.4 a tool needs a new personal token at least every 30 days by
  default; `mix requests` creates its own in each run.
- Passwords, social sign-in, and two-factor authentication can be added
  later without changing users, roles, or sessions.

## D43. Serve /api next to /api/v1 until the web client moves

**Status.** Accepted in step 7.3; step 7.4 removed the unversioned routes
after the web client's step 4.1 was deployed.

**Context.** D42 moves the resources under `/api/v1`. The deployed web client
calls `/api/members` and the other unversioned paths, and moves only in its
step 4.1; a router that served only `/api/v1` would break it in production
until then.

**Decision.**

- The router serves every resource route under `/api/v1` and, during the
  transition, the same routes under `/api`, with the same controllers. A test
  checks that every `/api/v1` route has its unversioned twin.
- Links and `Location` headers point to `/api/v1` whichever path was asked,
  so clients learn the new paths from the responses.
- The OpenAPI document, the request files, and the HTTP tests describe and
  use only `/api/v1`. `ApiSpec.documented_route?/1` decides what the document
  describes, and the test that every route has a request file uses it too.
- The health check stays at `/api/health`, and the OpenAPI document and its
  reference page at `/api/openapi` and `/api/docs`, all unversioned.
- Step 7.4 removes the unversioned resource routes once the web client's
  step 4.1 is deployed, and checks the deployed client still works.

**Reason.** Neither repository has to deploy at the same moment as the other,
and production never breaks; the duplicated routes live only a few steps.

**Consequences.**

- Until step 7.4, the router lists the resource routes twice.
- The HTTP tests moved to `/api/v1` took the prefix `[RM_7_3]`, as the test
  naming rule asks.

## D44. Implement sign-in in an Identity context

**Status.** Accepted in step 7.5.

**Context.** D42 decided sign-in by magic link, sessions in a cookie, CSRF
protection, personal tokens, and email delivery, starting from
`phx.gen.auth`. The generator writes one `Accounts` context with HTML pages
and a Phoenix session, while this project has hexagonal contexts with ports,
an `Accounts` name already used by the ledger's accounts, and a JSON:API
without sessions.

**Decision.**

- **Context.** A new `Identity` context owns users and their tokens, with the
  ports and adapters of the other contexts. It keeps the tables and the token
  handling of `phx.gen.auth`, `users` and `users_tokens` with a hash per
  token and context, rewritten rather than generated into the project.
- **Ports per kind of token.** Each kind of token has its own port, named
  for its clients: `SignInLinkStorer` inserts and redeems link tokens,
  `SessionStorer` inserts, finds, and deletes sessions, and
  `PersonalTokenStorer` inserts, finds, lists, and deletes personal tokens.
  One port for every token would take a context argument and allow
  operations that make no sense, such as redeeming a session.
- **Every token hashed.** Sessions are stored as hashes too, unlike the
  generator's, so a copy of the database authenticates no one.
- **Link.** The emailed link is the web client's `SIGN_IN_URL` with the token
  in the fragment, `#token=...`, so it never reaches a server log or a
  `Referer` header. The web client posts it to `POST /api/v1/sessions`.
- **Answer.** A request for a link answers `202` whether the email is known
  or not, and a failed delivery is logged without changing the answer.
- **CSRF.** The token is an HMAC-SHA256 of the session token with the
  endpoint's secret, returned in `meta.csrfToken` by `signIn` and
  `fetchCurrentUser`, and checked in `X-CSRF-Token` on cookie requests that
  change state. It needs no storage and changes with each session.
- **Rate limits.** Hammer counts in ETS, since one machine serves the API: 20
  requests for links per hour from an address and 5 for an email. Behind
  Fly.io the address is `Fly-Client-IP`.
- **Personal tokens.** Secrets start with `le_pat_`, so secret scanners can
  recognize them; a token has a name and lasts until revoked.
- **Users.** Created by `mix loyalty_engine.create_user` or
  `LoyaltyEngine.Release.create_user/2`; `operator` is a flag of the user,
  while the partner and member roles will come from links.
- **Email.** The sender is "Loyalty Engine" at `MAIL_FROM`, a plain address,
  and the body is plain text. Development keeps emails in Swoosh's local
  mailbox, served at `/dev/mailbox`, which lets `mix requests` follow the
  whole flow.

**Reason.** The project's own structure keeps the reviewed ideas of
`phx.gen.auth` while each piece stays testable through its ports. A token in
the fragment and hashed sessions narrow what logs or a database copy expose,
and a stateless CSRF token fits an API that keeps no session state.

**Consequences.**

- The web client's step 5.2 reads the token from the fragment, sends
  requests with credentials, and sends the CSRF token when it changes state.
- Counters restart with the machine, and a second machine would need a shared
  store for them.
- Expired tokens remain as rows until a cleanup is added.
- Request files that sign in run only where the development mailbox exists,
  not against the deployed API.

## D45. Scope the ledger to partners from a Partners context

**Status.** Accepted in step 7.6; amended in step 11.14 (D72).

**Context.** D42 decided that every partner operation is scoped to the
partner of the user or the key, but the ledger had one demo program, no
partners, and public endpoints until step 7.9. Step 7.6 also bundled the
operator's onboarding of partners and the invitations of their users.

**Decision.**

- **Split.** Step 7.6 adds partners, programs owned by a partner, users linked
  to one partner, the scope, and `GET /api/v1/programs`. Partners and their
  users are created with tasks, as the first operator is. The operator's
  onboarding with an invitation email becomes step 7.13, and the invitations
  of colleagues step 7.14, so the existing step numbers and tickets keep
  theirs.
- **A Partners context.** `LoyaltyEngine.Partners` owns the `partners` table.
  Programs in `Ledger` and users in `Identity` store the partner's public id,
  as a wallet stores its member's (D19), with a foreign key and restricted
  deletion, so neither context depends on `Partners`. A user with a partner
  has the `partner_user` role.
- **Currencies unique on the platform.** A currency code names one program in
  every view: a member's wallet holds accounts of several partners, operators
  see them all, and exchanges between programs (section 14) name both. Two
  partners cannot use the same code, and a taken code answers
  `currency_taken`.
- **The scope is an argument.** Every `Ledger` operation but opening a wallet
  and the reconciliation takes the partner's public id first. The stores
  filter by `programs.partner_id`: another partner's currency is not found,
  as are its transactions, and a wallet, global like its member, shows only
  the accounts of the partner's programs. Members stay global until step 7.7
  enrols them by partner (D46).
- **Who acts until step 7.9.** The ledger and member routes authenticate
  optionally. A partner user acts for their partner. An anonymous caller and
  a user of no partner, such as an operator, act for the demo partner, which
  a migration creates with a fixed public id to own the demo program.
  Credentials that are sent are still checked, including the CSRF token of a
  cookie write, so the web client sends `X-CSRF-Token` on every write.
  Amended in step 11.14: no one acts for the demo partner by default, which
  stays as an ordinary partner (D72).

**Reason.** An explicit argument keeps the scope visible in every signature
and testable without a connection, and filtering in the stores keeps another
partner's data from ever being loaded. Answering anonymous callers as the
demo partner keeps the deployed web client and the request files working
until step 7.9 requires credentials. A platform-wide currency code avoids
showing members and operators two programs under the same name, at the cost
of partners competing for codes.

**Consequences.**

- `mix loyalty_engine.create_partner NAME --currency CODE` creates a partner
  with its first program, and `create_user --partner ID` its users; releases
  run `Release.create_partner/2` and `create_user/2`.
- A taken currency code tells a partner that another program uses it.
- Step 7.9 replaces the demo partner fallback with a rejection, and step 7.10
  gives operators their own views instead of the demo partner's.

## D46. Enrol a partner's customers as links to global members

**Status.** Accepted in step 7.7; amended in step 11.1.

**Context.** D42 decided that a member is global, that a partner enrols its
customers with its own reference and an email, and that a partner sees only
what it gave. It left open whether enrolling emails the customer. Until step
7.7 any caller registered members with a name and an email and saw them all,
and members have no verified email until members sign in (section 9).

**Decision.**

- **Enrolments.** The `Members` context owns an `enrolments` table: the
  partner's public id, the member, the customer reference, unique per
  partner, and the name the partner gave. A partner enrols a member once. The
  member keeps only its email, and its name moves to the enrolments, so each
  partner gives its own.
- **Link by email.** An enrolment links the member whose email matches,
  without regard to case, or creates one with its wallet, in the same
  transaction. Section 9 adds verification when members sign in; until then
  the email given by the first partner identifies the member.
- **Same routes.** `POST /api/v1/members` enrols, with `customerReference`
  required, and the members' `GET` routes, including their wallets, answer
  only the partner's enrolments, with `404` for other members. The resource
  keeps its type and the member's public id, and its attributes are the
  reference and name the partner gave and the member's email. A wallet fetched
  by its id and the movements on it stay global like the member, showing only
  the partner's accounts (D45).
- **Notice.** After the commit, the customer gets a plain-text email naming
  the partner and the reference. A failed notice is only logged. The seed of
  fake members passes `notify: false`.
- **Ports by client.** D38 gave each use case its own port, so every port
  had one operation. A port now serves one client and groups what that client
  needs: `MemberEnroller` (`link_member`, `enrol`) for enrolling,
  `MemberDirectory` (`list`, `fetch`) for reading a partner's members, which
  replaces `MemberLister` and `MemberFetcher`, and `EnrolmentNotifier` apart,
  because its adapter sends email. Step 7.15 applies the rule to `Ledger`
  and `Identity` (D56).
- **One mailer.** `Infrastructure.Mailer` sends every email, and `MAIL_FROM`
  moves to the `Infrastructure` configuration.
- **One email.** Until step 11.1 the enrolment also kept the email the partner
  gave. It could differ from the member's only in case, since it is what links
  them and neither changes, so step 11.1 removed it. A partner still gives the
  email to enrol a customer, and reads the member's.
- **Existing members.** The migration enrols every member in the demo
  partner, with its public id as reference and the name and email it was
  registered with, then removes `members.name`.

**Reason.** Keeping the routes and the resource type avoids breaking the web
client, which only adds a field to its form, while the attributes already show
only the partner's view. Linking by email meets the acceptance criterion, two
partners reach one member, without waiting for member sign-in. A notice tells
people why a platform they never used has their email.

**Consequences.**

- Two partners can link the same person only when they give the same email;
  section 9 decides how a member links enrolments made with other emails.
- The first partner's email becomes the member's, and the other partners read
  it in that case. So a partner may notice that another one enrolled the
  member before, but not which.
- If members can change their email one day, what their partners read must be
  decided again: today it would show them the new one.
- Earning on a wallet by its id does not check the enrolment; a partner learns
  wallet ids only from its own members, and step 7.9 requires credentials.
- Every enrolment sends an email in production, through Resend.
- Fewer ports and Mox doubles, each closer to what its client does; a test of
  one reader stubs the whole directory.

## D47. Keep the partners' API keys in Identity and revoke them by date

**Status.** Accepted in step 7.8; amended in steps 11.3, 11.18, and 11.21.

**Context.** D42 decided the form of the keys, `le_live_<id>_<secret>` in
`Authorization: Bearer`, their SHA-256 hash compared in constant time, the
secret shown once, several revocable keys per partner with their last use,
and that a key acts as its partner except to manage keys and users. Step 7.8
had to place them, choose what revoking does, and route them.

**Decision.**

- **Identity owns the keys.** An `api_keys` table next to the users' tokens,
  with the partner's public id, as `users.partner_id` does (D45). Identity
  already hashes and checks secrets; Partners stays a list of companies.
  Following D46, `ApiKeyManager` serves `ManageApiKeys` (insert, list, and
  revoke) and `ApiKeyVerifier` serves `AuthenticateApiKey` (find the active
  key and record its use).
- **The secret.** `le_live_`, a lookup id of 16 lower-case base32 characters,
  `_`, and 32 random bytes in URL-safe base64. The unique lookup id finds the
  key without comparing a secret to every hash; the hash covers the whole
  secret.
- **Revoking keeps the key.** It sets `revoked_at` once, and the list keeps
  the key with its last use, so a partner sees which systems had access and
  until when. A revoked key never authenticates.
- **Routes.** `GET`, `POST /api/v1/api-keys` and `DELETE
  /api/v1/api-keys/:id` act for the partner of the current user, as
  `/programs` does, and `DELETE` answers `200` with the revoked key. Only a
  partner user manages keys: a user of no partner answers `403`
  `partner_user_required`, and a key answers `403` `api_key_not_allowed`.
- **Authentication.** `Auth` tells a key from a personal token by its prefix.
  Only the `partner_scoped` routes accept keys, which act as their partner;
  `last_used_at` is written on every authenticated request.

**Reason.** One context for every secret keeps hashing, comparison, and
`Auth` in one place. Keeping revoked keys costs a row and gives the partner an
audit trail. Accepting keys only where a partner's data is served makes the
exception of D42 a property of the routes, not of each controller.

**Consequences.**

- `mix requests` creates a partner and its user, `partner@example.com`, to
  manage keys and call the partner's routes with one.
- Every request with a key writes its `last_used_at`; a busy partner would
  need it written at most once a minute.
- Step 7.9 makes credentials required on the partner's routes, so a key
  becomes the way a partner's systems reach them.
- The web client manages the keys in its step 5.5.
- Step 8.17 lets a partner delete a revoked key for good, with
  `POST /api-keys/:id/archival`, since `DELETE /api-keys/:id` already
  revokes. The key is archived, not deleted: `transactions.acted_by_api_key_id`
  references it with `ON DELETE RESTRICT` (D58), so its row stays while no
  list shows it again. Only a revoked key is archived, so a deletion never
  stops a system; an active one answers `409` `api_key_active`.
- Step 11.3 lets a partner limit a key to address ranges, so a leaked key is
  useless from elsewhere:
  - `api_keys.allowed_ips` keeps at most 20 IPv4 or IPv6 ranges in canonical
    CIDR form, as text, since the domain parses and compares them; a single
    address is its `/32` or `/128`, and a range with bits set after its
    prefix is rejected rather than widened. Empty, the default, allows any
    address, as before.
  - They are set on creation, `allowedIps`, recorded in the details of
    `api_key_created` when there are any, and replaced on an active key with
    `PATCH /api-keys/:id`, recorded as `api_key_allowed_ips_set`; a revoked
    key answers `409` `api_key_revoked`. Since step 11.11 the CORS policy
    allows `PATCH`, so the web client can send it.
  - The client's address is the peer, or the header that `client_ip_header`
    names, `fly-client-ip` behind Fly.io's proxy, which sets it. An IPv4
    range also contains its addresses mapped into IPv6. A key with ranges is
    refused when the address is unknown.
  - The header is trusted because Fly.io's proxy overwrites it. Step 11.18
    checked it on 2026-12-13 through `debug.fly.dev`, Fly's echo app behind
    the same proxy: a request carrying a forged `Fly-Client-IP` arrived with
    the client's real address, also with the header given twice, while the
    `X-Forwarded-For` it carried was only appended to. So a client cannot
    choose the address that the sign-in throttle and the keys' ranges see,
    and `X-Forwarded-For` is never read. The machines take public traffic
    only through that proxy; a request from Fly's private network carries no
    such header and falls back to the peer. Behind another proxy,
    `CLIENT_IP_HEADER` must name a header that proxy overwrites.
  - The address is checked after the secret, so only a holder of the secret
    learns of the limit, with `403` `api_key_address_not_allowed`, and a
    refused request records no use.
  - A range is a second barrier, not a replacement for the secret: many
    clients, such as serverless ones, have no fixed address, so it stays
    optional. Request signing, mTLS, or short-lived OAuth2 tokens would be
    the next steps for a production system.
- Step 11.21 records the sign-in throttle's scope. `Sessions.Throttle` counts
  in ETS, on each machine, so every limit, per address and per email, holds
  per machine: with more machines, a client can reach the limit on each.
  The deployment runs one machine, and `docs/DEPLOYMENT.md` says so where the
  machines are tuned. Running more needs a shared count, such as a table in
  PostgreSQL or a distributed counter.

## D48. Require credentials on every endpoint but health, reference, and sign-in

**Status.** Accepted in step 7.9; amended in step 11.14 (D72).

**Context.** Until step 7.9 the members, wallets, programs, and transactions
routes answered anonymous callers as the demo partner (D45), so anyone could
enrol members and move points in the deployed demo.

**Decision.**

- **Required everywhere.** `Auth` no longer has an optional mode: every route
  that uses it answers `401` `unauthenticated`, with `WWW-Authenticate:
  Bearer`, without a valid session cookie, personal token, or, on the partner
  routes, API key. The health check, the API reference, and the requests that
  sign in stay open.
- **Operators keep the demo partner.** A user of no partner, such as an
  operator, still acts for the demo partner on the partner routes, so the web
  client's Partner section keeps working for operators until step 7.10 gives
  them their own views. Operators name their partner since step 7.22 (D60),
  and no user acts for the demo partner by default since step 11.14 (D72).
- **OpenAPI.** Every partner operation declares the `sessionCookie` and
  `bearerToken` schemes and `401`, and its writes the `X-CSRF-Token` header.
- **Requests.** `mix requests` creates an API key of `Requests Partner`, and
  the files of `members/` and `ledger/` send it with the partner's currency,
  from the variables `apiKey` and `currency`.

**Reason.** Closing the public writes is the point of the step; an optional
mode left in `Auth` would only invite a route to forget its credentials.
Sending an API key from the request files exercises the credential that a
partner's systems use. Keeping operators on the demo partner avoids breaking
the web client before the operator views exist.

**Consequences.**

- The HTTP tests sign in an operator with `ConnCase.sign_in_operator/1`, which
  keeps their demo-partner data; those changes are mechanical and keep their
  `[RM_X_Y]` prefixes.
- The web client already sends visitors to sign in before a section opens, so
  it needs no change.
- Running the request files against the local server or the demo needs an API
  key of one of your partners and its currency.

## D49. Give operators read-only views across partners

**Status.** Accepted in step 7.10.

**Context.** Every route acted for one partner (D45), and operators, who have
no partner, acted for the demo partner (D48). An operator needs to see the
whole platform: which partners exist, their programs and size, and a member's
enrolments and balances across partners.

**Decision.**

- **Routes.** `GET /api/v1/operator/partners`, `/partners/:id`, `/members`,
  and `/members/:id`, in an `operator` pipeline: `Auth` without API keys, then
  `RequireOperator`, which answers `403` `operator_required` to other users;
  since step 9.9, `RequireRole`, shared with the members' routes (D67).
- **Summaries.** A partner shows its name, its programs included, and
  `memberCount`, the number of customers it enrolled. A member shows the
  email, every enrolment with the partner's id and name, the customer
  reference, and the name the partner gave, and their wallets with the
  accounts of every program.
- **Ports per reader.** The views read through new ports, `PartnerCatalog`,
  `MemberCatalog`, `ProgramOverview`, and `WalletOverview`, implemented by the
  existing Ecto stores, and new facade functions; the partner-scoped ports
  keep their partner argument.
- **Paginated lists** with detail endpoints, as the other collections (D18).
- **The demo partner stays.** Operators keep acting for the demo partner on
  the partner routes until the web client's step 6.1 gives them these views.

**Reason.** Separate routes and ports keep the unscoped reads out of the
partner's paths, so a bug in a partner route cannot widen its scope. Composing
facades in the controller, as the members endpoint does, keeps each context
the owner of its data without a new cross-context query. Summaries without
transactions keep the step small; activity per partner is step 7.11.

**Consequences.**

- An API key never reaches the operator views, even one of an operator, since
  keys belong to partners (D47).
- The views are read-only; onboarding partners from the API is a later step.
- `operator/browse_platform.http` signs in as the operator once for both
  views, within the limit of 5 links per hour for one email.

## D50. Summarize a partner's activity with net totals per program

**Status.** Accepted in step 7.11; amended in step 7.16.

**Context.** The web client's dashboard could show only the number of
members: the API exposed no points totals, and summing each wallet's history
in the browser does not scale.

**Decision.**

- **One endpoint.** `GET /api/v1/activity`, in the `partner_scoped` pipeline,
  answers one `activities` resource with the partner's id: `memberCount`,
  `programs` with `name`, `currency`, `earned`, `redeemed`, and
  `outstanding`, and the relationship `latestTransactions`, whose
  transactions and member accounts are included. Since step 7.16 the
  accounts' wallets are included too, once each, with their `member` and the
  touched `accounts`, so a client links a transaction to its member without a
  request per wallet.
- **Net of reversals.** `earned` and `redeemed` are the sums of the entries
  of the program's issuance and redemption accounts, so reversals subtract;
  `outstanding` is the sum of the member balances.
- **Aggregates.** One query groups the entries by account and the accounts
  by program; another reads the 10 latest transactions. No wallet is read on
  its own.
- **A fixed number.** The 10 latest transactions, without pagination.
- **Port.** `ActivitySummarizer`, implemented by `LedgerStore`, which already
  scopes transactions to a partner's programs.

**Reason.** Net totals keep the ledger's identity visible, `earned -
redeemed = outstanding`, and come from the system accounts the double entry
already keeps, without classifying transactions. A singleton resource fits a
summary that is not a collection. A fixed short list matches the dashboard,
and the wallet history covers the rest.

**Consequences.**

- Operators see the demo partner's activity here until the web client lets
  them choose a partner (D48, D49).
- A future expiration would add a column from the expiration account.
- Step 8.13 removes `latestTransactions`, its included resources, and the
  port's `latest_transactions/2`: no client read them since the web's step
  7.15 pages the partner's transactions (D61), so the activity no longer
  loads ten transactions and their graph on every read.

## D51. Onboard a partner in one transaction and invite its first user

**Status.** Accepted in step 7.13.

**Context.** Partners and their users were created only by Mix tasks and
release commands, in separate steps, and a new user learned of their access
only from the operator. D45 planned an operator flow with an invitation.

**Decision.**

- **One request.** `POST /api/v1/operator/partners`, for operators only,
  takes a `partners` document with `name`, `currency`, an optional
  `programName`, the partner's name by default, and an optional `userEmail`.
  It answers `201` with the partner as `GET /operator/partners/:id` does,
  and `Location`.
- **All or none.** `Partners.onboard/2` registers the partner, creates the
  first program in `Ledger`, and registers the partner user in `Identity` in
  one transaction. `Partners` depends on both for it; neither depends on
  `Partners`. A rejected part rolls back the others, and its error names the
  onboarding's attribute: `name`, `programName`, `currency`, or `userEmail`,
  with `taken` for a name, currency, or email already in use.
- **Invitation.** After the commit, `Identity.invite_user/2` stores an
  `invitation` token, valid once for 7 days, and emails its link, the
  sign-in page with the token in the fragment, as a sign-in link. `SignIn`
  accepts either kind, so the web client needs no change. A failed delivery
  is only logged: the user can ask for a sign-in link.
- **Console.** `create_partner --user EMAIL` and `Release.create_partner/2`
  with `user:` onboard the same way without the email, because a console does
  not deliver mail in every environment. Both release commands print their
  errors to standard error.

**Reason.** One transaction never leaves a partner without its program or
user. A separate token context keeps the 15-minute sign-in links short while
an invitation waits for a person who does not expect it. Sending the email
after the commit never invites a user that was rolled back.

**Consequences.**

- An invitation is not resent: once expired, the user asks for a sign-in link
  with the same email.
- Step 7.14 reuses `invite_user/2` for colleagues invited by a partner user.

## D52. Let operators act for a chosen partner and record who acts

**Status.** Accepted in step 7.17; amended in step 11.5.

**Context.** An operator acted for the demo partner on every partner route
(D48), so supporting a partner meant signing in as one of its users. No
transaction or API key recorded who acted.

**Decision.**

- **A header per request.** On the partner routes an operator names the
  partner they act for with `X-Partner-Id`; without it they act for the demo
  partner. A partner user or an API key that sends it gets `403`
  `partner_choice_not_allowed`, and an unknown partner answers `404`
  `partner_not_found`. `PartnerScope` decides it and assigns the actor too.
- **API keys.** Their routes run `PartnerScope` without API keys.
  `ManageApiKeys` receives the scope's partner and allows the partner's own
  users and operators; anyone else gets `not_allowed`, still `403`
  `partner_user_required`.
- **Columns, not an audit log.** `transactions` gain `acted_by_user_id` and
  `acted_by_api_key_id`, at most one set (`transactions_one_actor`), and
  `api_keys` gain `created_by_user_id` and `revoked_by_user_id`, all public
  ids with foreign keys. The partner is already the program's or the key's.
  Rows from before step 7.17 have none.
- **Outside the fingerprint.** The ledger receives the actor as
  `{:user, id}` or `{:api_key, id}` and sets it on the validated request
  after its fingerprint, so a retry by another actor still returns the
  original transaction, with its original actor (D28).
- **Rendered.** A transaction has an `actor` relationship to `users` or
  `apiKeys`, and an API key `createdBy` and `revokedBy` relationships to
  `users`.

**Reason.** A header keeps the server stateless and lets the web client send
the operator's choice with each request, without a session setting. Columns
keep the record next to what it describes, with referential integrity and no
extra writes; public ids keep the ledger free of Identity's internal ids.

**Consequences.**

- The web client's step 6.4 sends the header and shows whom the operator acts
  for.
- Deleting a user or an API key that acted is restricted; neither is deleted
  today.
- Since step 11.5 every API key has its creator: `created_by_user_id` is not
  null. The keys from before step 7.17, which had none, were deleted for good
  by the migration, not archived, since this is a demo. Their imports, with
  their rows, went with them, and so did their transactions, the reversals of
  those in turn, whoever made them, their entries, and the webhook events of
  all of them, with their attempts and pending jobs (an exception to D29).
  Their audit entries stay, as the log is append-only, and their snapshots
  still name the keys (D58).

## D53. Summarize the platform with the aggregates of a partner's activity

**Status.** Accepted in step 7.18.

**Context.** Operators see every partner and member one page at a time (D49)
and act for a chosen partner (D52), but had no totals of the whole platform.
A partner's activity already sums its programs' net points (D50).

**Decision.**

- **One resource.** `GET /api/v1/operator/summary` returns one
  `platformSummaries` resource whose id is always `platform`: `partnerCount`,
  `memberCount`, and `programs`, each with the net `earned`, `redeemed`, and
  `outstanding` of D50 and its `partnerId` and `partnerName`, as an
  operator's enrolments name their partner. It has no latest transactions,
  which belong to a partner.
- **Aggregate queries.** Partners and members are counted with one `COUNT`
  each; a member counts once, however many partners enrolled them. The
  programs' totals reuse the query of a partner's activity without its
  partner filter, behind a `PlatformSummarizer` port of the operator's views.
- **A partner's activity.** It is `GET /api/v1/activity` with `X-Partner-Id`,
  the document partner users see, rather than a new operator route.

**Reason.** One query per figure keeps the summary cheap whatever the size of
the platform. Sharing the aggregate keeps a partner's totals and the
platform's equal by construction. Reusing the activity endpoint avoids a
second route and document for the same data.

**Consequences.**

- The web client's step 6.5 shows the summary in the Operator section and a
  partner's activity through its client for that partner.

## D54. Search the operator's members with a partial email filter

**Status.** Accepted in step 7.19.

**Context.** The operator's view of every member is a list of pages (D49): to
find one member, an operator had to page through them all.

**Decision.**

- **JSON:API filter.** `GET /api/v1/operator/members?filter[email]=text` keeps
  the members whose email contains the text, in any case, and pages them as
  before. An empty text, another filter, or another parameter answers `400`
  `bad_request` (D17).
- **Literal text.** The store matches with `ILIKE` and escapes `%`, `_`, and
  `\`, so the text is never a pattern.
- **Counted and linked.** `meta.total` counts the matching members, and the
  pagination links keep the filter.

**Reason.** `filter` is the JSON:API family for narrowing a collection, and a
substring in any case finds a member from what an operator remembers, such as
a name or a domain. Escaping keeps a search for `_` from matching everything.

**Consequences.**

- Without an index for substrings, the search scans the members; a trigram
  index can serve it when the platform grows.
- The web client's step 6.6 adds a search box to the Operator's members.
- Since step 7.25 `filter[partner]`, a partner's public id, keeps the members
  that partner enrolled, each still with all their enrolments, alone or with
  `filter[email]`; the links keep both. As in the audit log's filter (D57), an
  id that is not a UUID keeps no member rather than answering `400`, and the
  web client's step 7.14 opens a partner's members through it.

## D55. Let operators reconcile the ledger with a read-only GET

**Status.** Accepted in step 7.20.

**Context.** `Ledger.reconcile/0` checks the ledger's invariants without
changing anything (D34), but an operator could only run it from a remote
console on the release.

**Decision.**

- **A GET.** `GET /api/v1/operator/reconciliation` runs the check on each
  request and returns one `reconciliations` resource whose id is always
  `ledger`, for operators only. It is safe and repeatable, so it is a `GET`
  rather than a `POST` that would suggest a stored run.
- **Each discrepancy.** `reconciled` says whether the ledger reconciles, and
  `discrepancies` lists each one with its `kind`, `unbalanced_transaction` or
  `balance_mismatch`, its `subject`, a `transactions` or `accounts` type and
  public id, its `currency`, and the `expected` and `actual` amounts.
- **No history.** Runs are not stored; the remote console stays available.

**Reason.** The check is cheap enough to run on demand at the demo's size,
and returning it as it is keeps one source of truth. Naming the subject by
type and public id lets an operator find it through the API.

**Consequences.**

- Each request scans the whole ledger (D34); a stored or scheduled run can
  replace it when the ledger grows.
- The web client's step 6.7 runs it from the Operator section.

## D56. Group the Ledger and Identity ports by client

**Status.** Accepted in step 7.15.

**Context.** D38 gave each `Ledger` use case its own port, in folders by
capability, so the context had 15 ports of one or two operations, each with
its Mox double. D44 grouped the `Identity` token ports by kind of token, so
`SessionStorer` served both `SignIn` and `Authenticate`. D46 set the rule for
`Members`: a port serves one client and groups what that client needs.

**Decision.**

- **Ledger.** The ports live flat in `ledger/ports/`: `WalletOpener` for
  `Members`; `WalletDirectory` for the wallet readers; `PointsMover` for
  earning, redeeming, and reversing; `TransactionHistory` for the transaction
  readers; `ProgramCreator` for `OnboardPartner`, which creates a partner's
  first program, and `ProgramDirectory` for the partner's program readers,
  split because writing and reading have different clients;
  `ActivitySummarizer` for a partner's dashboard; `LedgerOverview` for the
  operator's views, which replaces `ProgramOverview`, `WalletOverview`, and
  `PlatformSummarizer`; and `LedgerReconciler`.
- **One adapter per port.** `LedgerOverview` gets its own `OverviewStore`,
  the only store whose queries span every partner. `LedgerQueries` holds the
  queries it shares with `LedgerStore` and `WalletStore`: the programs'
  totals and the accounts with their program.
- **Identity.** One port per use case: `SignInLinkIssuer`,
  `InvitationIssuer`, `SessionStarter`, `TokenVerifier`, and
  `PersonalTokenManager`, all implemented by one `TokenStore` over
  `users_tokens`, which replaces `SignInLinkStore`, `SessionStore`,
  `PersonalTokenStore`, and their shared `Tokens`. `UserFinder` becomes
  `SignInLinkIssuer.fetch_user_by_email/1`. `UserRegistrar`, the API key
  ports, and `SignInLinkSender` stay.
- **Partners.** Its ports already serve one client each: `PartnerRegistrar`
  for `RegisterPartner`, which `OnboardPartner` calls, `PartnerFetcher` for
  `FetchPartner`, and `PartnerCatalog` for `ListPartners`.
- **Distinct names.** Callbacks that one adapter implements for several
  ports have distinct names, such as `insert_session/2` and
  `insert_personal/3`, and name what they return: `MemberDirectory` lists
  and fetches a partner's enrolments with `list_enrolments/2` and
  `fetch_enrolment/2`, and `MemberCatalog` every member with
  `list_members/2`, `fetch_member/1`, and `count_members/0`, instead of
  `list`, `list_all`, `fetch`, `fetch_any`, and `count`. `LedgerStore` lists
  a wallet's transactions with `list_transactions/3`, not `list_by_wallet/3`,
  and `WalletStore` a member's wallets with `list_wallets_by_member/3` and
  `list_wallets_by_members/2`.
  An adapter that stores one kind of record, such as `PartnerStore`,
  `ProgramStore`, `WalletStore`, or `ApiKeyStore`, keeps short verbs such as
  `fetch` and `list`, because its name says what they return.

**Reason.** A port per client says what each use case needs from storage,
and changes with it; a test of a use case sets the expectations of one
double. Folders per capability and ports per operation multiplied files
without adding meaning.

**Consequences.**

- `SignInLinkSender` still serves `RequestSignInLink` and `InviteUser`: it is
  split by technology, as `EnrolmentNotifier` is (D46).
- Behaviour did not change; the tests' expectations changed mechanically and
  keep their prefixes.

## D57. Keep an append-only audit log, recorded by the API

**Status.** Accepted in step 7.21. Amended in step 11.27: the use cases
record the log, starting with `Members`, in step 11.28 `Ledger`, and in step
11.29 `Identity` and `Partners`. Replaced in step 11.30 by D74 for who
records the log; the audit context, its entries, the append-only store, and
reading the log still apply.

**Context.** Since step 7.17 an operator acts for any partner, and nothing
recorded who did what across the platform. Transactions and API keys record
their actor (D52), but enrolments, onboardings, and tokens do not, and an
operator had no single place to read them.

**Decision.**

- **A new `Audit` context** owns `audit_entries`, with the ports
  `EntryRecorder` for `RecordAction` and `EntryCatalog` for `ListEntries`,
  both implemented by `EntryStore`.
- **The API records, atomically.** A controller makes its change through
  `AuditTrail.record_with/5`, and `Audit.record_with/4` runs the change and
  records the action with the request's actor, its partner, and the subject,
  in one transaction. The actor and partner are already in `conn.assigns`,
  so no use case needs a new argument; a rejected change records nothing,
  and a failed entry rolls the change back.
- **Jobs after the outermost commit.** `Infrastructure.Transaction.run/1`
  joins a transaction already open, and `after_commit/1` defers a job until
  the outermost one commits. Enrolling a member and onboarding a partner
  defer their emails with it, so no notice or invitation goes out for a
  change that is rolled back. The jobs live in the process that runs the
  transaction.
- **Actions.** Enrolling a member, earning, redeeming, reversing,
  onboarding a partner, and creating or revoking an API key or a personal
  token. Sign-in and sign-out are not recorded.
- **Actors.** A user or an API key, as transactions record (D52), with its
  email or name at that moment as a label. Amended in step 11.27: or a
  system actor, by its fixed id and name, such as `seed`.
- **Snapshots.** An entry keeps public ids and the label, without foreign
  keys, so it outlives what it names.
- **Append-only.** `EntryStore` only inserts, and a statement trigger
  rejects any update, delete, or truncate. A unique index on the action,
  subject, and partner, with `NULLS NOT DISTINCT`, makes a retried request,
  which answers its original transaction again, record nothing new.
- **Reading.** `GET /api/v1/operator/audit-entries` lists the entries newest
  first, a page at a time, with each partner's name; `filter[partner]`
  narrows them, and the pagination links keep it. `Query.page_and_filter/2`
  replaces `page_and_email_filter/1` for both operator lists.

**Reason.** Recording from the controllers keeps the use cases unchanged and
puts each action next to the endpoint that does it, and one transaction
around the change keeps the log complete. Recording inside each store would
be atomic too, but every use case and store would need the actor.

**Amendment in step 11.27.** Recording from the controllers leaves out every
change made from anywhere else, an import, a job, or a task, makes each new
entry point remember to record, and puts the domain's knowledge of what to
keep, such as a movement's member, in the controllers. So the use cases
record the log, the same way for every change, whatever calls them:

- **One actor type.** `Audit.Actor` is a user or an API key, by public id
  with its email or name, or a system actor, `{:system, id, name}`. `Auth`
  assigns it as `:actor` on every authenticated request, instead of
  `PartnerScope`, and the ledger takes the same type (D52), ignoring the
  label.
- **System actors are declared one by one.** A change that no user or key
  makes acts as a system actor that `Audit.Actor` declares for its job or
  task, with a fixed id written in the module: only `seed/0`, for the fake
  members of `Release.seed_members/2`, so far; the first operator's
  bootstrap (step 11.29) and the expiry of points (section 13) will declare
  theirs. No actor has an empty id, so an entry's `actor_id` stays required,
  and the id points to no row, as every id of the log (D57). A test fails
  when `Actor.seed()` is used outside `Release`. The tests act as
  `TestActors.test_actor/0`, a user, so they take an ordinary request's
  path.
- **The facade takes it.** Each facade function that changes state takes
  the actor, and its use case runs its change through `Audit.record_with/4`,
  with the partner, subject, and details it knows. A test lists those
  functions and checks that each takes it.
- **The whole use case is the change.** Every use case that changes state
  has one shape: its `call` is `Audit.record_with(action, actor, fn -> ...
  end, &entry/1)`, and everything it does, its checks and reads too, runs in
  that function, in the transaction. Any error rolls it back and records
  nothing, wherever it fails, and the checks see the data the change writes.
  `entry/1` takes the entry from the result, or answers `:unchanged` when
  the change found nothing to change, such as a name set to the one it had,
  which records nothing.
- **Only changes.** The log records changes that happened, not attempts: a
  rejected one has no subject, would break the one entry per action and
  subject, and would let any caller grow a table that cannot be purged.
  Denied requests belong to the logs.
- **Nothing irreversible inside.** Emails, HTTP calls, and webhooks wait for
  the commit, with `Transaction.after_commit/1` or a job, so a change that
  rolls back sends nothing.
- **Members first.** Enrolling and renaming a member record `member_enrolled`
  and `member_renamed`, the latter each time the name changes, with both
  names. An import records them with the actor of its upload, whose label it
  keeps since then, and `seed_members` as the system.
- **Step by step.** `Ledger` (step 11.28), `Identity` and `Partners` (step
  11.29), and `Webhooks` and `Imports` (step 11.30) follow, and then
  `AuditTrail` goes.

The cost is an argument more in each signature that changes state, and the
`Audit` dependency of the contexts that record, both explicit in the code.

**Amendment in step 11.28.** `Ledger` records earning, redeeming, and
reversing as `points_earned`, `points_redeemed`, and `transaction_reversed`,
with the details the transactions controller built (D58), and the movement
functions take an actor, no longer `nil`:

- **The member through a port.** `MovementEntry` reads the member's email
  through the ledger's `MemberLookup` port, which `Bridges.LedgerMembers`
  implements with `Members.fetch_any_member/1`, since `Members` depends on
  `Ledger` and a direct call would make a cycle. Keeping only the member's
  id would have spared the port, but lost the email as it was then.
- **Imports too.** Each operation of an import is recorded, as the actor of
  its upload, the same as any other movement. It loads its transaction back
  and reads the member to describe it, seven queries more per operation, so
  the movement option `load: false` (D68) goes. Skipping the entry for
  imports would have kept them faster, but made a second way to move points.
- **A user that exists.** A movement records the user or key that made it
  (D52), so a test that moves points acts as a user that
  `TestActors.user!/0` inserts.

**Amendment in step 11.29.** `Identity` and `Partners` record their changes
from their use cases, with the actions and details their controllers
recorded (D58): creating and revoking a personal token, creating, limiting,
revoking, and archiving an API key, inviting and revoking an operator,
onboarding a partner, and inviting a user. Their controllers no longer call
`AuditTrail`, which keeps only the `Webhooks` and `Imports` controllers and
always takes the partner that `PartnerScope` chose.

- **The user and the actor.** Each of those functions already takes the
  user whose role allows the change, and now the actor too, as every other
  function that changes state does. Deriving the actor from the user would
  have spared the argument, since only users call them, but made these
  functions the only ones that do not take it.
- **The partner each knows.** A personal token is recorded for its user's
  partner, if any, a key for its partner, an invited user for theirs, an
  onboarding for the new partner, and an operator for none, as the
  controllers did.
- **A revoked token as it was.** `PersonalTokenManager.delete_personal/2`
  returns the deleted token, and `Identity.revoke_personal_token/3` returns
  it, so the entry keeps its name without reading the token first.
- **The release.** `Release.register_partner/2`, behind `create_partner` and
  its Mix task, onboards as `Actor.release()`, the second system actor, since
  no one signs in to a release, as for the platform's first partner. Acting
  as an operator named by email would fail before the first operator exists.
  A test checks that only `Release` acts as it.
- **Tests read the setup's tokens.** A test that creates a token or a key
  through the facade to sign in records it too, so the tests that read the
  log expect those entries, the oldest.

**Consequences.**

- The change's own transaction joins the audit log's, so its row locks are
  held for one more insert.
- A change made outside the API, such as a Mix task or the remote console,
  is not recorded. Amended in step 11.27: a change through a facade that
  records it is, whatever calls it.
- `ConnCase` stubs the audit ports with `EntryStore` for every API test.

## D58. Record each audit entry's details as a snapshot

**Context.** An audit entry named its subject only by type and public id
(D57), so an operator could not see whose points moved, how many, or in
which program, and a key's name or a member's email may later change.

**Decision.**

- Each entry keeps a `details` JSON map, written with the entry in the same
  transaction and never updated, like the actor's label.
- The controller that records the action describes its result: a movement's
  member (id and email), signed amount, currency, and program name, and the
  reversed transaction of a reversal, which `Ledger` describes since step
  11.28 (D57); an enrolment's member and customer reference; an API key's or
  personal token's name; an onboarding's partner, program, and currency,
  which `Identity` and `Partners` describe since step 11.29. Since step
  11.30 every use case describes its own result (D74): an endpoint's URL,
  and whether it is enabled, a redelivered event's id, and an import's
  number of rows too.
- The API renders the details in camelCase as the `details` attribute of
  `auditEntries`.

**Reason.** A snapshot shows what the action did as it was then, keeps the
log append-only, and reads the log without joining other contexts.

**Consequences.**

- Entries recorded before step 7.23 have empty details.
- Revoking a personal token reads it first, to record its name. Amended in
  step 11.29: the deletion returns it (D57).
- The entries about the API keys that step 11.5 deleted stay, with their
  snapshots, which are now the only record of those keys and of what they
  did.

## D59. Let partner users invite their colleagues

**Context.** Only an operator's onboarding or a release command added users
to a partner (D45, D51), so a partner could not grow its own staff.

**Decision.**

- `POST /api/v1/users` invites a colleague by email to the partner the
  caller acts for, on the `partner_users_scoped` routes of the API keys: a
  user of the partner, or an operator acting for it (D52). An API key, a
  user of no partner, or one of another partner answers `403`.
- `Partners.invite_user/3`, beside onboarding, checks the inviter, registers
  the colleague as a user of the partner, and defers the invitation email to
  the outermost commit, as onboarding does (D57).
- The invitation is audited as `user_invited`, whose subject is the user and
  whose details are their email (D58).

**Reason.** `Partners` already orchestrates `Identity` to onboard a partner,
and the same rule as the keys keeps one answer to who manages a partner.

**Consequences.**

- The web client must recognize `user_invited` and the `users` subject
  before it reads an audit log with an invitation.
- Every invited user has the partner user role; there are no finer roles.
- Since step 7.24 `GET /api/v1/users` lists the partner's users to the same
  callers, without pages, as the API keys are, since a partner's staff is
  small; `Identity` reads them through the `UserDirectory` port.

## D60. Require operators to name the partner they act for

**Status.** Accepted in step 7.22; amended in step 11.14 (D72).

**Context.** An operator who sent no `X-Partner-Id` acted for the demo
partner (D52), so a missing choice silently read or wrote another partner's
data.

**Decision.** `PartnerScope` answers `400` `partner_required` to an operator
without `X-Partner-Id` on every partner route, the API keys' and the
partner users' included. Partner users and API keys still act for their own
partner without it, and a user of no partner and no role still acts for the
demo partner. Amended in step 11.14: that user, and a member, act for no
partner (D72).

**Reason.** An operator acts for many partners, so the API cannot guess one;
refusing is safer than acting for the wrong partner.

**Consequences.**

- The web client's Partner section at `/partner`, which acted for the demo
  partner for an operator, must stop offering it to operators (web step 6.9).
- `ConnCase.sign_in_operator/1` names the demo partner in `X-Partner-Id`.

## D61. List a partner's transactions at the root of the transactions

**Context.** The web client showed only a partner's 10 latest transactions,
from its activity (D50), and the wallet history reaches one wallet at a
time, so no client could page through all of a partner's transactions.

**Decision.** `GET /api/v1/transactions`, in the `partner_scoped` pipeline,
answers a page of the partner's transactions, newest first by insertion time
and then by id, paginated as D18 decides, without filters. It includes the
member accounts the transactions touch and those accounts' wallets, once
each, as the activity does since step 7.16, so each transaction leads to its
member. `Ledger.list_partner_transactions/2` serves it through the
`TransactionHistory` port, whose `LedgerStore` shares the ordering and the
page with the wallet history.

**Reason.** The collection's root path is where JSON:API clients look for
it, already holds each transaction at `/transactions/:id`, and is scoped by
the partner as every partner route is. Including the wallets avoids a
request per row to show its member.

**Consequences.**

- The activity kept its 10 latest transactions for the dashboards that still
  read them, until step 8.13 removed them, since none did (D50).
- Filters, such as by kind or member, can be added to this collection later.
- Since step 7.27 the page also includes each transaction's member as the
  partner enrolled them, a `members` resource the same as `GET
  /api/v1/members` renders, so a client names the member by their customer
  reference and name without a request per row. Only the requesting partner's
  enrolments are read, so another partner's references never leak.

## D62. Notify partners of movements with signed webhooks delivered by Oban

**Status.** Accepted in step 8.1; steps 8.2 to 8.4 implement it, step 11.16
restricts where a delivery connects, step 11.17 what the demo receiver keeps,
and step 11.19 how much of an answer a delivery reads.

**Context.** Partners learn of earns, redemptions, and reversals only by
asking the API. A partner's systems, such as a shop or a CRM, need to react
when a movement happens, even one an operator made for it (D60). A
notification must never be lost when the movement commits, nor sent for one
that rolls back, and a partner that is down must receive it later.

**Decision.**

- **Events.** Each movement notifies its partner with one event of a type
  per kind: `transaction.earned`, `transaction.redeemed`, and
  `transaction.reversed`. Other changes, such as enrolments, do not notify
  yet; a new type can be added without changing these. D68 adds
  `import.completed` in step 10.6.
- **Payload.** A JSON body with the event's public id (`evt_…`), its `type`,
  its `timestamp`, and `data`: the transaction as `GET
  /api/v1/transactions/:id` renders its attributes, with its public id, its
  member's customer reference, and its entries. The body is built and stored
  when the event is recorded, so every attempt sends the same bytes.
- **Duplicates.** Delivery is at least once, so a partner may receive an
  event twice. The event's id repeats unchanged in every attempt, and the
  partner discards an id it already processed.
- **Endpoint and secret.** A partner has at most one endpoint, an `https`
  URL, with a secret `whsec_…` that the API generates and shows once. Its
  users manage it, and operators acting for the partner (D60). The API must
  sign with the secret, so it cannot store a hash, as it does for tokens: it
  stores the secret encrypted with AES-256-GCM, with OTP's `:crypto`, under a
  key held in a Fly secret.
  Rotating the secret replaces it; a partner without an endpoint, or with a
  disabled one, records no events.
- **Signature.** The [Standard Webhooks](https://www.standardwebhooks.com/)
  scheme. Each request carries `webhook-id` (the event id),
  `webhook-timestamp` (Unix seconds of the attempt), and `webhook-signature`,
  `v1,` followed by the Base64 HMAC-SHA256 of `id.timestamp.body` with the
  secret. A partner rejects a timestamp more than 5 minutes from its clock,
  which bounds replays, and compares signatures in constant time.
- **Enqueued with the movement.** The use case that records a movement also
  records its event and inserts its Oban job, in the same Ecto transaction
  as the ledger entries, through `Infrastructure.Transaction.run/1`. A movement
  that rolls back leaves neither, and a committed one always has both, so no
  event is lost (transactional outbox). The job carries only the event's id.
- **Delivery.** A `Webhooks.Deliver` worker in its own Oban queue `POST`s the
  stored body with a 10-second timeout. Only a `2xx` answer delivers it; any
  other status, a timeout, or a connection error fails the attempt. Since
  step 11.19 a delivery keeps only the answer's status and stops reading at
  the body's first chunk: Req's timeout bounds each wait for data, not the
  whole body, so an endpoint answering an endless body would otherwise fill
  the API's memory before the job's timeout stops it.
- **Retries.** Oban retries a failed attempt up to 8 attempts in all, with a
  growing backoff: 5 seconds, 5 minutes, 30 minutes, 2 hours, 5 hours, and
  10 hours twice, about 28 hours in all. A partner's outage of a day loses
  nothing.
- **Failed events.** After the last attempt the event is marked `failed`,
  the queue of failed events, which partners and operators can list and
  redeliver; a redelivery enqueues a new job for the same event and id.
- **Attempt log.** Every attempt is recorded, append-only: its number, when
  it ran, its duration, and the response status or the error, without the
  response body. The event keeps its status: `pending`, `delivered`, or
  `failed`.

**Reason.** Oban keeps its jobs in PostgreSQL, the same database as the
ledger, so inserting the job in the movement's transaction is the outbox
itself, and Oban already owns retries, backoff, concurrency, supervision,
and pruning, which a hand-written poller would reimplement (AGENTS.md).
Standard Webhooks is a published scheme with libraries in most languages,
so partners verify the signature without code of ours. Storing the event
and its attempts in our own tables, not only in Oban's jobs, keeps the
history after Oban prunes them, and lets partners see why a delivery failed.

**Consequences.**

- Step 8.2 adds Oban, uses the Req already present, and adds the tables of
  the data model and the worker; step 8.3 the endpoints to manage the
  endpoint, list events and attempts, and redeliver a failed event; step
  8.4 verifies them, and the web client's step 8.1 shows them in the Partner
  section.
- A partner's slow or failing endpoint delays only its own deliveries, in a
  queue apart from the emails' jobs.
- An endpoint that keeps failing is not disabled automatically yet; that,
  and more events, can come later.
- The movement's request waits for no delivery: webhooks never slow down or
  fail an earn, redemption, or reversal.
- Since step 8.3 only the partner's users and operators set the endpoint and
  rotate its secret; an API key gets `403`, since a key that leaked could
  otherwise send the partner's events to another URL. A key does list the
  events with their attempts and redeliver a failed one, so the partner's
  systems recover from an outage on their own. Only a `failed` event is
  redelivered; any other answers `409`.
- Step 8.4 verifies the guarantees end to end, with Oban running the queue,
  and adds `Signature.verify/4`, the partner's check, which the tests and
  the demo receiver of step 8.5 use.
- Since step 11.16 a delivery connects only to public addresses. An `https`
  URL could name `127.0.0.1`, `169.254.169.254`, a private range, or a
  `*.internal` name of Fly's network, and each attempt's error, which the
  partner reads, told whether the connection was refused, timed out, or
  failed TLS: a blind probe of the platform's network. `PublicAddress`
  judges an address public outside IANA's reserved IPv4 blocks and inside
  IPv6's global unicast `2000::/3` outside its reserved blocks, judging an
  IPv4 address written as IPv6, mapped or through NAT64, as IPv4.
  `Destination` resolves the host through the `AddressResolver` port, and
  only when every address is public returns one. Setting the endpoint
  refuses a host that is or resolves to another with `invalid_format`, and
  accepts a name that does not resolve yet. Each delivery resolves it again,
  so a name that later resolves elsewhere (DNS rebinding) fails the attempt
  without connecting, with a neutral error, and connects to the checked
  address itself, giving Mint the host for `Host`, SNI, and the
  certificate's check. Plain `http` to the local server, where
  `allow_local_http` allows it, and the demo receiver are exempt. The errors
  of an attempt to a public address keep their detail, which helps a partner
  fix its own server.
- Since step 8.5 every partner has an endpoint at the demo receiver, a plug
  of the API that checks each delivery's signature and lists what it
  received, so the demo notifies with no setup and the web client's switch
  turns it on and off. Step 8.5 created it the first time a partner's
  endpoint was read; step 8.7 creates it when the partner is registered,
  through the partners' `RegistrationNotifier` port, which
  `Bridges.PartnerWebhooks` implements, and a migration gave the existing
  partners theirs. No read writes: the lazy insert ran in each movement's
  transaction, deadlocked concurrent first reads, and could overwrite a URL
  a partner had just set. A `PUT` only updates, so only a rotation shows the
  secret. A partner without an endpoint no longer records nothing; a disabled
  endpoint does. The receiver keeps what it received in memory only, as a
  demo needs no more, and since step 8.8 only the partner reads it, under
  `/api/v1` with its credentials: step 8.5 listed it to anyone who knew the
  partner's id, though the payloads name its members. Since step 8.10 it
  answers `413` to a body over 1 MB and `400` to one it cannot read, keeping
  neither, and counts an event's arrivals only for a failure chosen with
  `times`, so its memory stays bounded. Since step 11.17 it keeps only the
  deliveries whose signature verifies: its route is public, so anyone who
  knew a partner's id, such as the demo partner's fixed one, could fill the
  partner's inbox with forged deliveries, listed as unverified. A forged one
  answers `401` and is not kept. The `verified` attribute stays, always
  true, since the web client reads it. Since step 8.11
  `Webhooks.put_endpoint/2` returns each invalid field's error code, as the
  ledger's requests do, instead of its changeset, so the HTTP application
  does not know Ecto's changesets. Plain http to
  `localhost` is accepted outside production, for the local server.
- The audit log records an action once per subject, so a retried request
  records it once. A partner changes its one endpoint, and may redeliver an
  event, more than once, so each of those changes is recorded under a new
  subject id, with the endpoint's URL or the event's id as its details.
  Since step 8.16 the controllers ask `Audit` for it with the subject
  `{type, :each_time}`, and the audit context makes the id, so no controller
  works around its once-per-subject rule.
- Step 8.2 first added Cloak for the encryption and replaced it before
  merging: `cloak` and `cloak_ecto` carried advisories, for their AES-CTR
  cipher and their PBKDF2 field, that did not reach AES-GCM, but kept
  `mix hex.audit` failing. An Ecto type of about 30 lines over `:crypto`'s
  AEAD call does the same with no dependency.
- Since step 8.2 the ledger calls its own `MovementNotifier` port inside the
  movement's transaction. A bridge outside both contexts,
  `Bridges.MovementWebhooks`, implements it with the facade
  `Webhooks.record_movement/2`, so `Ledger` does not depend on `Webhooks`,
  and `Webhooks` is entered only through its facade. No context's adapter
  implements another context's port. A redelivery's attempts continue the
  event's numbering, so the attempt log stays one sequence per event.
- Two attempts of one event may overlap, both reading it `pending`. Since
  step 8.9 the store reads the event's status under the lock that numbers
  its attempts and never demotes `delivered`, so a failure that ends after
  the success is recorded and cannot make an acknowledged event be delivered
  again.

## D63. Publish a partner API reference apart from the internal one

**Status.** Accepted in step 8.6; amended in step 11.20, which pins Scalar
with Subresource Integrity and a Content Security Policy.

**Context.** The API reference of D40, public at `/api/docs`, described every
operation: the operators', the users' sessions, the API keys, and the audit
log, which only the web client calls. A partner needs only what its systems
call with an API key, and how to receive its webhooks (D62), which OpenAPI
3.0 cannot describe. The internal operations should not be published, and a
partner should not read the operators' headers.

**Decision.**

- **Two documents.** `ApiSpec` stays the internal document, of every
  operation, which the HTTP tests check responses against.
  `PartnerApiSpec` derives the public one from it: the health check and the
  routes of the `partner_scoped` pipeline, the only ones an API key reaches,
  found from the router, so a new partner route is published with no list to
  keep. It drops the `X-Partner-Id` and `X-CSRF-Token` headers, declares the
  API key as the only security scheme, and keeps only the schemas its
  operations and webhooks refer to.
- **Webhooks in the document.** The partner's document is OpenAPI 3.1, the
  first version with `webhooks`, so the three events, their signature
  headers, and their payload sit beside the operations. `open_api_spex`
  builds 3.0 documents: the webhooks are written as a plain map, added as an
  extension of the document, and the version is set to `3.1.0`.
- **The guide in the document.** The document's description is the guide to
  the webhooks: verifying a delivery, with a Standard Webhooks library;
  answering; retries; duplicates and order; and the endpoint and its secret.
  Scalar renders it with the reference, so the partner has one page.
- **Where each is served.** `/api/openapi` and `/api/docs` serve the
  partner's document. The internal one is served only in development, at
  `/dev/api/openapi` and `/dev/api/docs`, and both are exported and checked
  by `mix quality`, so the internal one is still reviewed in the repository.

**Consequences.**

- A partner reads only what it can call, with no operator or session
  concepts, and learns to receive its webhooks on the same page.
- A route added to `partner_scoped` is published, and one added elsewhere is
  not, without changing the partner's document; a test compares it with the
  router.
- The webhooks' payload is described by hand, beside `Webhooks.Payload`,
  since the domain's payload has no OpenAPI schema; the description must
  follow when the payload changes.
- The web client's developers read the internal reference locally, or in
  `openapi.json`; production no longer serves it.
- Step 8.18 publishes the internal document as read-only documentation, apart
  from the API: GitHub Pages serves it at
  <https://tolbier.github.io/loyalty-engine-api/>, with the same Scalar page,
  from the exported `openapi.json`, after each merge that changes it. The API
  still serves only the partner's reference; the page shows the operators'
  surface, which opens no access, since every route still checks its
  credentials and roles.
- Step 11.20 pins Scalar. `/api/docs` is served from the API's origin, where
  the session cookie goes, and loaded `@scalar/api-reference@1`, a moving
  major version without integrity, so a compromised package or CDN would have
  run with the visitor's session. Both pages now load one exact file, such as
  `@scalar/api-reference@1.88.0/dist/browser/standalone.js`, with an
  `integrity` hash and `crossorigin`, and a Content Security Policy runs only
  that file and the page's inline mount, by its SHA-256: `default-src 'none'`,
  inline styles, which Scalar injects, images from the page, `data:` and
  `blob:`, requests to the page's origin, and no base, form, or framing.
  Scalar needs nothing else: it uses the system's fonts and no workers. The
  API sends the policy as a header; GitHub Pages sends no custom headers, so
  `pages/index.html` carries it as a `meta` element, which cannot forbid
  framing. A test keeps both pages on the same file and hash. Dependabot and
  the dependency audit do not see a CDN script, so updating Scalar is by hand:
  change the version and the hash in the controller and the page.
  With the browser's developer tools open, the console reports that the
  policy blocked `standalone.js.map`, Scalar's source map: the tools fetch it
  under the page's `connect-src 'self'`. It is expected and left so; no
  visitor's page loads it, and allowing it would only show Scalar's sources
  unminified in the tools.

## D64. Let operators manage the operators

**Status.** Accepted in step 8.20.

**Context.** Operators were created only by a console task on production,
`mix loyalty_engine.create_user --operator` or its release equivalent, and
nothing removed one. Each new operator, and each one to remove, needed a
shell on the server.

**Decision.**

- **Any operator manages the operators.** `GET`, `POST`, and
  `DELETE /api/v1/operator/operators/:id` list them, invite one by email, and
  revoke another. There is no admin role above the operator; the console
  still creates the first one.
- **Inviting.** It registers an operator, or gives the role back to a user of
  no role, such as a revoked operator, and emails an invitation valid once for
  7 days, as a partner's first user gets (D51). An email of a partner user or
  of an operator answers `422` `taken`, so each user keeps one role.
- **Revoking.** It clears the `operator` flag and deletes every token of the
  user, so their sessions and personal tokens stop working at once; the user
  stays, since the audit log and the API keys they created name them.
  Revoking oneself answers `409` `operator_self_revocation`. Both users are
  locked first, in a fixed order, and the revoker must still be an operator:
  two operators who revoke each other at once leave one, so the platform
  always keeps an operator.
- **Status and last sign-in.** `users.last_signed_in_at` is set when a
  session starts; an operator is `invited` until it is set, then `active`.
  The migration fills it in from each user's latest session.
- **Audited each time.** `operator_invited` and `operator_revoked` are
  recorded with a subject id of their own and the user's id and email in the
  details, since one user can be invited and revoked more than once, and the
  log records an action on a subject once.

**Consequences.**

- Adding and removing operators needs no shell, and each change is audited
  with who made it.
- Any operator can remove any other: an accepted risk while operators are a
  few trusted people; an admin role would be the next step.

## D65. Hand the demo over with permanent operator links

**Status.** Accepted in step 8.21.

**Context.** Showing the operator's side of the demo to someone meant
creating their user and waiting for an emailed link, valid once for 15
minutes. The demo should open with one link, kept by its holder.

**Decision.**

- **A permanent token.** A `demo_link` user token signs in as its operator
  any number of times and never expires. Only its hash is stored, as for
  every token (D42); its URL is shown once, by the release console that makes
  it. Each user has at most one, and making another replaces it.
- **Only operators, only from the console.** `Release.create_demo_link/1`
  makes the email's user an operator if needed, and a partner user's email is
  refused. A demo link of a user who is no longer an operator signs in no
  one, and revoking the operator (D64) deletes it with their other tokens.
  `Release.delete_demo_link/1` deletes one; the app offers no way to.
- **The emailed link's format.** The URL is the sign-in page with the token
  in its fragment, as an emailed link's, and `POST /api/v1/sessions` takes
  it, so the web client signs in with it unchanged. `SignIn` tries a demo
  link last and says how the user signed in.
- **A switch.** `DEMO_LINKS_ENABLED`, off unless `true`, turns every link on
  or off without a deployment; setting it with `fly secrets set` restarts the
  machine.
- **Audited.** Each sign-in with a demo link records
  `signed_in_with_demo_link`, with its own subject id each time and the
  operator's email.

**Consequences.**

- Anyone who holds a link is a full operator: an accepted risk for a demo,
  limited by one link per person, the switch, the console's deletion, and the
  audit log. A link that leaks is deleted, or every link switched off.
- A link survives a sign-out and a restart, unlike a session, until it is
  deleted, replaced, or switched off.

## D66. Fail a share of the demo receiver's deliveries

**Status.** Accepted in step 8.25.

**Context.** The demo receiver could fail only deterministically, with
`?fail=503&times=2` typed into the endpoint's URL, so the retries and the
failed events could not be tried by hand from the web client, whose switch
only points the endpoint at the demo receiver.

**Decision.**

- **An attribute of the endpoint.** `PUT /api/v1/webhook-endpoint` takes
  `demoFailureRate`, an integer from 0 to 100, with `demoReceiver: true`, and
  the resource shows it, 0 for a partner's own URL. Any other value answers
  `422`.
- **Kept in the URL.** The use case writes it into the demo receiver's URL as
  `?fail=503&rate=30`, and 0 as the bare URL, so there is no migration, and
  the receiver reads it as it reads `fail` and `times`. An endpoint is the
  demo receiver whatever its query.
- **Drawn per arrival.** The receiver fails each arrival with that
  probability, with `:rand`, so an event can fail, be retried, and pass, or
  fail every attempt and end failed.

**Consequences.**

- The tests fix the draws with a seed, since the receiver draws in the test's
  process.
- Like `fail` and `times`, the rate applies only to the demo receiver; a
  partner's own URL is unaffected.

## D67. Let a member sign in and read their own wallets

**Status.** Accepted in step 9.1.

**Context.** Partners enrol customers as members with an email (D46), but
only existing users receive a sign-in link, so a member cannot sign in to see
their points. A person may also be enrolled by two partners with two emails,
and so be two members with two wallets.

**Decision.**

- **User at the first link, member at sign-in.** A link requested for an
  email that has a member but no user registers a user of no role, with the
  member's email, and sends the link, since a token belongs to a user. Signing
  in links the user to the member of their email, in `user_members`, which
  gives the `member` role; a user that already has that email, such as a
  partner user, gains it the same way. `Identity` finds the member through a
  port that a bridge implements with the `Members` facade, because `Members`
  depends on `Identity` through `Partners`. Revised in step 9.3: the user was
  to be created when the link is opened.
- **One session for every role.** The sign-in form does not ask which role
  the person signs in as; the session carries all of them, and the web client
  may only choose the section it opens first.
- **Linked, not merged.** A member adds another email with
  `POST /api/v1/me/emails` and verifies it with a link; their user is then
  linked to both members. Members, wallets, and the ledger are not merged.
  Refined in step 9.4: the link's token, without a session, verifies the
  email with `POST /api/v1/email-verifications`; the answer does not reveal
  whether a member has the email, and an email without a member links
  nothing and is not kept; a member may be linked to several users, since
  each controls its email. Refined in step 9.5: signing in and verifying an
  email link the member through one use case, `LinkMember`, with its own
  `MemberLinker` port, as each port serves one client (D46). Refined in
  step 9.7: the email of an unopened link is kept only until the next
  verification is requested after it expires, by any user, rather than
  deleted by a scheduled job.
- **Read only, under `/me`.** Step 9.2 adds `GET /api/v1/me/wallets`, the
  wallets of every linked member with a balance per program, and
  `GET /api/v1/me/transactions`, their history in every program, newest first
  and paginated. A member never moves points.
- **What a member sees.** Each balance and movement names its partner,
  program, and currency. The partner's `customer_reference` and the name it
  enrolled stay private to the partner, and nothing of other members is
  shown.

**Consequences.**

- Anyone who controls a member's email can sign in as that member, as with
  every magic link (D42).
- A person with two members sees two wallets; merging them would rewrite the
  ledger and is left out.

## D68. Import a partner's file with one Broadway pipeline over PostgreSQL

**Status.** Accepted in step 10.1; steps 10.2 to 10.7 implement it, and
steps 10.9 and 10.11 amend its recovery, step 10.12 its progress, step 10.15
the limits of a file, steps 10.16 and 11.28 the queries of an operation, and
step 11.7 what wakes the producer.

**Context.** A partner that joins the platform, or that closes its tills at
night, has thousands of customers and operations to send. One request each is
slow for it, and applying them all within one request would hold the
connection, and could leave the work half done with no record of where it
stopped.

**Decision.**

- **One endpoint, from the API or the web.** A partner's systems upload the file
  with an API key, and its users, or an operator acting for the partner (D60),
  from the web client with their session. Both use `POST /api/v1/imports`, with
  the same rules.
- **JSON Lines.** The body of `POST /api/v1/imports` is the file itself, with
  `Content-Type: application/jsonl`, one JSON object per line. Each has a
  `record`, `customer` or `operation`, and a `customerReference`. A customer
  may have a `name` and an `email`, both needed to enrol it. An operation has
  an `operationId`, a `type`, `earn` or `redeem`, a `currency`, an `amount`,
  and an optional `externalReference`. Every other route keeps requiring
  JSON:API (D17).
- **Rejected whole or accepted whole.** The upload checks only the file's
  shape: valid JSON, known records with their fields of the right type, the
  customers before the operations, an `operationId` of 1 to 200 printable ASCII
  characters, at least one line, and at most 10 MB and 50,000 lines. A file
  that fails stores nothing and answers `413` for its size and `422`
  otherwise, naming the line. Since step 10.15 a line has at most 10,000 bytes,
  which any acceptable values fit in: decoding JSON takes many times its size
  in memory, so one line of intricate JSON as long as the file could take some
  300 MB, and the machine has 512. The `Members` and `Ledger` rules, such as an
  email's format or a positive amount, are each row's outcome instead.
- **Rows are the queue.** An accepted file becomes an `imports` row and one
  `import_rows` row per line, in one transaction with its audit entry (D57), and
  answers `202`. The file is not kept. A row is `pending`, `applied`, or
  `failed` with a reason code, and the row of an applied operation keeps its
  transaction, so a partner sees what each line did. An import is `processing`
  until none of its rows is pending, and then `completed`, even when some
  failed.
- **One pipeline.** `Imports.Pipeline`, a Broadway pipeline supervised by the
  application after the `Repo` and Oban, serves every import, so a large one
  delays those behind it. Its GenStage producer reads pending rows, oldest
  first, as the processors demand them. Four processors, well below the pool
  of 10 connections, call the `Members` and `Ledger` facades, and a batcher
  stores the outcomes.
- **Waking the producer.** Until step 11.7 the producer looked again every
  second when no rows were left: some 86,400 queries a day with no imports,
  and a new file waited up to a second. Since then the transaction that stores
  an import's rows runs `pg_notify` on the channel `import_rows_pending`, which
  PostgreSQL delivers only when it commits. `RowArrivals`, a process
  supervised with the pipeline that listens on its own connection, tells the
  producer, which reads at once. The producer also reads again when rows are
  acknowledged, which can release the operations that waited for their
  customers. A slow poll, every 30 seconds by default
  (`IMPORT_POLL_INTERVAL_SECONDS`), covers a notification lost while the
  listener reconnects, and the first read at start recovers the rows pending
  after a crash. `LISTEN` needs a session connection, so `DATABASE_URL` must
  not go through a pooler in transaction mode; production uses Neon's direct
  connection.
- **Order.** The producer releases no operation of an import while one of its
  customers is pending, which is all that the two phases need. Rows are
  partitioned by partner and customer reference, so one processor applies a
  customer's rows in the order of the file, and a redemption does not overtake
  the earn that pays for it.
- **Customers.** An unknown reference is enrolled with `notify: false`. A known
  one changes only its name; a missing name or email changes nothing, and an
  email other than the member's, without regard to case, fails the
  row with `email_mismatch`. The operations of a customer whose enrolment
  failed fail with `unknown_customer`.
- **Operations.** The idempotency key of a movement (D28) is
  `import:<partner id>:<operationId>`, with the partner because keys are unique
  across the ledger. Uploading a file again makes a new import whose operations
  answer their original transactions and move nothing. A repeated
  `operationId` with other data fails with `idempotency_key_reused`. Since step
  10.16 a movement with `load: false` returns its transaction without loading
  its links, which the API's answer needs and an import does not. With its
  entries inserted together, an operation takes 11 queries instead of 16.
  Since step 11.28 the ledger records each operation in the audit log (D57),
  which needs those links, so the option is gone and an operation takes up
  to 18 queries.
- **Recovery.** Postgres holds the progress and the processes hold none worth
  keeping. After a crash or a deployment the producer reads the rows still
  pending, and a row applied but not yet stored as such is applied again without
  effect. An unexpected error is tried three times in place, so the customer's
  later rows wait, and then fails the row with `internal_error`; the partner
  uploads the file again. Two exceptions, since step 10.9. The outcome of a
  failed row is stored before the customer's next row runs, not with its batch:
  it leaves no transaction (D28), so a rejected redemption applied again could
  find the points of a later earn. Storing it is tried until it goes well,
  whatever the error, and that customer's rows wait. And an unavailable database
  is waited for, however long, both to apply a row and to store outcomes, rather
  than failing the row: it says nothing about it. Since step 10.11 the whole
  pipeline starts again when any of its processes dies, with a watchdog and a
  one for all supervisor, since Broadway starts again only some, and the rows
  in flight of the dead one would never end or would be applied twice.
- **Progress.** Since step 10.12 an import keeps how many of its rows are
  applied and how many failed, instead of counting them at each read, which was
  up to 50,000 rows every time a client asked. The counters change in the
  transaction that settles the rows, and only for those that were pending, so
  they cannot drift from them.
- **Who acts.** The import keeps the actor that uploaded it, a partner's user,
  an operator, or an API key, and its movements record that actor (D52). The
  audit log records the upload, not its rows.
- **One webhook.** The movements of an import notify no webhook, and
  `import.completed` notifies its end with its totals: 50,000 deliveries would
  flood the partner. Its `data` has the import's `id`, `totalRows`,
  `appliedRows`, `failedRows`, and `insertedAt`, and its `timestamp` is when it
  ended. It names no row: the partner reads the failed ones from the API. It is
  recorded in the transaction that completes the import, so an import whose end
  cannot be notified does not end, and its last rows are tried again (step
  10.6).

**Reason.** Broadway provides demand, ordered partitions, batches, and an
orderly shutdown, and a producer over a table needs little code. Oban, which
keeps the webhooks, would serve too, but a job per row stores every row twice,
and its open-source version does not order jobs by customer; a job per file
would need this concurrency written by hand. Rows in PostgreSQL survive a
deployment, which a file on the machine's disk does not, and need no file
storage service. JSON Lines suits two kinds of record, where a CSV would have
columns empty in each, and is read a line at a time as well. Changing an
email would move the customer to another member and wallet and leave their
points behind, so a file cannot do it.

**Consequences.**

- A spreadsheet cannot produce the file directly; a CSV reader could later
  produce the same rows.
- The order by customer holds in one instance of the API, as the demo runs. Two
  would apply every operation once, thanks to the idempotency key, but could
  swap those of a customer; running several needs a lock first.
- The demo's machine stops when no request arrives, so an import may pause and
  continue at the next request. The web client's polling keeps it awake.
- The producer queries once every 30 seconds while idle, and the listener
  keeps one more connection open, outside the pool.
- The rows keep customers' names and emails, as the members do, and nothing
  deletes them yet.
- `Ledger` needs an option that skips the notification of a movement, and
  `Members` a use case that renames an enrolment.
- The asynchronous batches of section 17 may become unnecessary; that section
  is reviewed when its turn comes.

## D69. Keep each context's tables in a PostgreSQL schema of its own

**Status.** Accepted and implemented in step 11.10.

**Context.** Every table belongs to one context, but until step 11.10 all of
them lived in `public`. Some names, such as `entries` or `accounts`, gave no
hint of their context, while others, such as `webhook_events` and
`import_rows`, carried it as a prefix, so the database followed no rule.

**Decision.**

- **A schema per context.** The tables of `Members`, `Ledger`, `Identity`,
  `Partners`, `Audit`, `Webhooks`, and `Imports` live in the schemas
  `members`, `ledger`, `identity`, `partners`, `audit`, `webhooks`, and
  `imports`.
- **Oban apart, Ecto in public.** Oban's `oban_jobs` and `oban_peers`, and
  its `oban_job_state` type, live in an `oban` schema with their own names,
  which Oban's `prefix` option names. They serve any context, not only
  `Webhooks`. Only Ecto's `schema_migrations` stays in `public`: Ecto reads and
  locks it while it migrates, so a migration cannot move it safely, and its
  location option would also change the default schema of every migration.
- **No repeated prefix.** A table's name does not repeat its schema's:
  `audit_entries` became `audit.entries`, `webhook_endpoints`,
  `webhook_events`, and `webhook_attempts` became `webhooks.endpoints`,
  `webhooks.events`, and `webhooks.attempts`, and `import_rows` became
  `imports.rows`. Their indexes, constraints, sequences, and triggers were
  renamed after them, such as `rows_status` and `entries_append_only`, since
  changesets derive constraint names from the table. The other tables keep
  their names, `imports.imports` among them.
- **Named, not searched.** Each Ecto schema sets `@schema_prefix`, and SQL
  written by hand, in tests too, names the schema. The search path stays
  `public`: both `ledger.entries` and `audit.entries` exist, and a search path
  would pick one silently.
- **Functions beside their tables.** The ledger's trigger functions moved to
  `ledger` without their `ledger_` prefix, such as `ledger.assert_balanced`,
  and qualify the tables and functions they call. The append-only functions of
  the audit log and of webhook attempts moved to `audit.reject_change` and
  `webhooks.reject_attempt_change`.
- **One reversible migration.** `ALTER TABLE ... SET SCHEMA` moves each table
  with its indexes, constraints, owned sequences, and triggers, and data stays
  in place. Rolling back restores every name in `public`. The data migration of
  step 8.7 that creates the missing webhook endpoints writes to `public`
  explicitly, since the `Endpoint` schema now points to `webhooks`.

**Reason.** A schema shows a table's owner in the database, where migrations,
`psql`, and the operators' tools see it, and states with the database what
the contexts state with Boundary in the code. Separate schemas also let a
context's tables be granted, dumped, or moved to another database together
later. A prefix in every name would have said the same with longer names and
no grouping. Naming the schema everywhere keeps queries unambiguous across the
two `entries` tables.

**Consequences.**

- A new table states its schema in its migration, with `prefix:` or a
  qualified name, and its Ecto schema sets `@schema_prefix`.
- Foreign keys across contexts, such as `enrolments` to `partners`, cross
  schemas, which PostgreSQL allows without change.
- Ad hoc SQL against the database names the schema, such as
  `SELECT * FROM ledger.transactions`.
- An upgrade of Oban runs its migrations with `prefix: "oban"`, and tests that
  read its jobs name the schema, such as `use Oban.Testing` with `prefix:`.
- Earlier decisions and steps keep the table names of their time.

## D70. Read the tuning settings from the environment

**Status.** Accepted and implemented in step 11.9.

**Context.** Step 11.8 listed the constants of the code in
[the configuration](CONFIGURATION.md). Some tune behavior per environment or
weigh security against convenience, such as how long a session lasts or how
many processors read an import, and changing them took a release. The client
address header of the rate limits was set only in `config/prod.exs`, for
Fly.io's proxy.

**Decision.**

- **Thirteen settings from the environment.** `config/runtime.exs` reads the
  validities of sign-in links, invitations, sessions, and email verifications;
  the sign-in throttle's window and its limits per address and per email; the
  import file's largest size and number of lines; the import pipeline's
  processors and batch size; and the webhook queue's concurrency and the
  pruner's age. Each is a positive integer in the unit its variable names,
  such as `SESSION_VALIDITY_DAYS`, with the constant's former value as its
  default, so an unset variable changes nothing.
- **`CLIENT_IP_HEADER`.** It names the header with the client's address,
  `fly-client-ip` by default in production and none elsewhere, and an empty
  value uses the connection's peer. It replaces the setting of
  `config/prod.exs`.
- **Validated at startup.** A value that is not a positive integer, or not a
  header name, stops startup with an error that names the variable.
- **Fixed in tests.** Tests use the defaults whatever the environment says,
  as with the page sizes (D9).
- **Read at run time.** The settings live in each capability's application
  environment and are read on use, through `Infrastructure.Config` in the
  domain, so no module keeps a copy in an attribute. The mailer writes each
  link's validity from them, in its largest whole unit, such as "1 hour".
- **Defaults in the API's descriptions.** The OpenAPI documents are built at
  compile time and committed, so their descriptions state the defaults.
  Step 11.12 publishes the values in force to partners.
- **The rest stay in the code.** Rules of the domain, the partners' contract,
  limits of the database or a protocol, and internal details keep their
  constants, for the reasons the configuration gives.

**Reason.** An operator can shorten sessions after an incident, ease the
sign-in limits for a demo, or fit the import pipeline to a larger database
pool with a restart. Defaults equal to the former constants keep every
environment unchanged, and strict validation turns a typo into a failed
deployment rather than a surprising limit. Keeping domain rules and the
contract in the code avoids values that would change what data is valid or
what partners rely on per environment.

**Consequences.**

- A new tuning setting is read in `config/runtime.exs` with `read_tuning`,
  tested in `runtime_config_test.exs`, and listed in the configuration.
- Changing a setting in production is a `fly.toml` or `fly secrets` change,
  without a build; an invalid value keeps the previous release running.
- Texts that state a configured value either read it, as the emails do, or
  say it is a default.

## D71. Publish the API's limits in force in one settings resource

**Status.** Accepted and implemented in step 11.12.

**Context.** Clients depend on values that the API fixes or, since step 11.9,
reads from its configuration: how webhooks are delivered and signed, the size
of an import file, the page sizes, a movement's largest amount, and the most
address ranges of an API key. They could read them only in hand-written text
of the reference, and the web client hard-coded some of them, so a different
configuration would break it until a new build.

**Decision.**

- **One resource for every client.** `GET /api/v1/settings` answers the
  singleton `settings`, id `current`, with the limits in force grouped as
  `webhooks`, `imports`, `pagination`, `movements`, and `apiKeys`. Any
  authenticated caller reads it: an API key, or any user's session or
  personal token, through the `any_caller` pipeline, with no partner, since
  the values are the same for all. The partner API's reference documents it.
- **Read from what applies them.** `LoyaltyEngine.Settings.current/0`, a
  facade of its own, gathers each value from the facade of the context that
  enforces it, and the page sizes from `Infrastructure.Page`, so what is
  published is what is enforced, configured values included.
- **A delivery policy in the domain.** `Webhooks.DeliveryPolicy` holds the
  attempts, the retry delays, the answer's time limit, and the signature's
  tolerance, which the Oban worker, the HTTP client, and `Signature` used to
  hold apart.
- **The reference from the same values.** The partner guide's webhook policy
  is written from `Webhooks.delivery_policy/0`, and the OpenAPI schemas take a
  movement's `maximum` and a key's `maxItems` from the domain. The
  descriptions of configured limits state the defaults and point to
  `settings`, since the documents are built at compile time.
- **A description, not a client's configuration.** Nothing changes through
  it; a client's own choices, such as a view's page size, stay in the client.

**Reason.** A single resource serves the web client, a partner's systems, and
any other client, which can adapt to a configured limit instead of failing on
it. Reading from the modules that apply the values keeps the published and
the enforced values one and the same. A partner-only route would have left
out the operator's and the member's views of the web client.

**Consequences.**

- A new limit that clients must respect is added to `Settings` and to the
  resource, read from the module that applies it.
- The longest names and references stay written in each resource's schema;
  generating them would need a function per context.

## D72. Act for a partner only as its user, its key, or an operator

**Status.** Accepted and implemented in step 11.14.

**Context.** A user who was not an operator and belonged to no partner acted
for the demo partner on the partner routes (D45, D60), a vestige of the
sections before operators. Members, who sign in since step 9.1 (D67), are
such users. A security review found that anyone whose email a partner
enrolled could sign in as a member and then, as the demo partner, read its
members' names and emails and earn, redeem, and reverse its points, though a
member never moves points (D67). The fake members' seed also enrolled them
only for the demo partner.

**Decision.**

- **No partner by default.** `PartnerScope` lets act for a partner only its
  users and its API keys, for their own partner, and operators, for the one
  they name in `X-Partner-Id` (D60). Any other user, such as a member or a
  user of no role, answers `403` `partner_user_required` on every partner
  route, the API keys', the partner users', and the webhook endpoint's
  included.
- **The seed takes a partner.** `mix loyalty_engine.seed_members --partner
  PARTNER_ID [--count N]` and `Release.seed_members/2` enrol the fake
  members for the partner of that public id, and refuse one that does not
  exist.
- **An ordinary demo partner.** The demo partner, its program, and its data
  stay, and `Partners.demo_partner_id/0` still names it, but no code acts for
  it unless it is the caller's partner or the one an operator names.

**Reason.** A default partner turns any user without a role into that
partner's staff; refusing is the safe answer, as D60 already decided for
operators. The fallback served a web client without operators, which no
longer exists. Removing the demo partner's data would destroy what the
deployed demo shows, for no gain in security.

**Consequences.**

- A member reaches only their own data, under `/api/v1/me` (D67).
- A user of no role, such as one who asked for a link before their member was
  linked, sees nothing until they get a role.
- Seeding fake members needs the public id of a partner, such as an
  operator's `GET /api/v1/operator/partners` gives.

## D73. Bring real-time updates first, and harden before the public demo

**Status.** Accepted on 2026-12-13, after the review of section 11; it
reorders the roadmap's later sections.

**Context.** After section 11, the roadmap went on with expiration (12),
exchanges (13), and real-time updates (14), then the public demo (15) and
asynchronous batches (16). The project is now also a public portfolio, read
by people who judge it as an Elixir/OTP system. The review also found gaps that
are not security: no property tests of the ledger, no error tracking or
metrics, a cold start on the first request, an untested restore, and no test
of the web client against the real API.

**Decision.**

- Real-time updates become section 12, before expiration (13) and exchanges
  (14): Phoenix PubSub and Channels show the platform's strengths best.
- A new section 15 hardens the platform for production before the demo opens:
  property tests of the ledger, error tracking and metrics with a scheduled
  reconciliation, the cold start, and a proven restore.
- The public demo becomes section 16, and asynchronous batches section 17.
- The web client's new section 13 generates its types from `openapi.json` and
  adds end-to-end tests against the real API; its portfolio milestone becomes
  section 14.

**Reason.** Real-time updates need nothing from expiration or exchanges, and
they are what a reader of the portfolio expects from Elixir. Hardening before
the demo opens means visitors meet a monitored, tested platform, and its
failures reach someone.

**Consequences.**

- The references to sections and steps 12 to 16 in the documents follow the
  new numbers.
- The end-to-end tests that the verification guidance left optional belong to
  the web client's section 13.

## D74. Record every change in the audit log from its use case

**Status.** Accepted in step 11.30. It replaces D57 for who records the log,
and gathers its amendments of steps 11.27 to 11.29; D57 still holds for the
audit context, its entries, the append-only store, and reading the log.

**Context.** D57 recorded the log from the controllers, through
`AuditTrail`, so a change made from an import, a job, a task, or the console
was not recorded, each new endpoint had to remember to record, and the
controllers knew what each entry keeps. Steps 11.27 to 11.29 moved the
recording of `Members`, `Ledger`, `Identity`, and `Partners` into their use
cases, and the review of section 11 asked for every change to be recorded
that way.

**Decision.**

- **Every use case that changes state records it.** Its `call` runs the
  whole use case, its checks and reads too, inside `Audit.record_with(action,
  actor, change, &entry/1)`, so the change and its entry commit together or
  not at all, whatever calls it. `entry/1` takes the partner, the subject,
  and the details from the result (D58), or answers `:unchanged`, which
  records nothing.
- **The facade takes the actor.** Each facade function that changes state
  takes an `Audit.Actor`: a user or an API key, which `Auth` assigns in the
  API and an import keeps from its upload, or a system actor that
  `Audit.Actor` declares for one job or task, `seed` and `release` so far.
  Only `Identity.sign_in/1` takes none: a sign-in with a demo link, the only
  one recorded, acts as the operator it signs in.
- **No controller records.** `AuditTrail` is gone. `ChangesByActorTest`
  lists the facade functions that change state and checks that each takes
  the actor, and fails when a module outside a `use_cases` directory calls
  `Audit.record_with/4`.
- **Only changes.** A rejected change records nothing: the log keeps changes
  that happened, not attempts, which belong to the logs.
- **Nothing irreversible inside.** Emails, HTTP calls, and webhooks wait for
  the outermost commit, through `Transaction.after_commit/1` or a job, so a
  change that rolls back sends nothing.
- **The last contexts.** `Webhooks` records setting the endpoint, rotating
  its secret, and redelivering an event, for the endpoint's or the event's
  partner, each time; `Imports` records accepting a file, with its number of
  rows, while the members it enrols or renames and its operations are
  recorded through `Members` and `Ledger` as the actor of its upload, since
  steps 11.27 and 11.28; and `Identity` records each sign-in with a demo
  link, which the sessions controller recorded.

**Reason.** The use case is the one place every caller goes through and the
one that knows what its change did, so the log is complete whatever makes
the change, and what an entry keeps lives with the change. Recording inside
each store would be atomic too, but would split one use case's entry across
its stores.

**Consequences.**

- Each function that changes state has an actor argument, and each context
  that records depends on `Audit`, which depends on none of them.
- The change's transaction holds its row locks for one more insert.
- A test that changes state through a facade records an entry, so it stubs
  the audit ports, through `DataCase.stub_audit_log/0` or the
  `EntryRecorder` double, and accepting a file needs the database.

## D75. Draw the whole application with Graphviz on a tiled poster

**Status.** Accepted in step 11.39.

**Context.** The review of section 11 asked for one picture of the whole
application, from its endpoints and OTP services through its facades, use cases,
ports, and adapters to its tables and external services, printed on 16 A4
portrait pages to lay out 4 by 4 on a board, and kept in step with the code. The
graph has about 190 nodes and 270 edges, in one band per context and one column
per layer. Mermaid, which draws the other documents' diagrams, lays out a graph
of that size poorly and cannot hold columns across bands.

**Decision.**

- **Generated, not drawn.** `LoyaltyEngineApi.ArchitectureGraph` builds the
  graph in Graphviz's DOT language from the router, the applications'
  supervision trees, the use cases documents, which their coherence test keeps
  in step with the code, and the references in the modules' sources. The DOT is
  committed as `docs/architecture/poster.dot`, and `ArchitectureGraphTest` fails
  when the code would generate another one; it needs no Graphviz, so it runs in
  CI.
- **Laid out by Graphviz's `dot`.** Clusters make the bands and ranks the
  columns (`rankdir=LR`, `newrank=true`). A call between two use cases of one
  context, which would run along a column, is written in the caller's label
  instead, and a call back to another context's facade does not constrain the
  layout.
- **Tiled by Chrome.** `bin/architecture-poster` prints one HTML page per tile
  through headless Chrome, as the other prints are made, each A4 page showing
  its part of the SVG with a 10 mm margin, 4 mm of overlap past its inner edges,
  crop marks, and its position, A1 to D4. It needs no other tool, such as
  mutool, and fails when the smallest text would print under 7 pt.
- **Tied to its graph.** `docs/architecture/prints.json` records the poster's
  PDF and SVG with `poster.dot` and the Graphviz version as their sources, as
  step 11.38 records the other prints, so a graph that changes without its
  poster fails `PrintsTest`. The poster carries the start of the graph's
  SHA-256, not a commit, which would change it at every commit.

**Reason.** Graphviz is the standard renderer for layered graphs of this size
and is easy to install; generating the DOT from the code makes the poster as
trustworthy as the tests that check its sources, and committing the DOT lets CI
check the poster without rendering it.

**Consequences.**

- Regenerating the poster needs mix, Graphviz, pdfinfo, and Chrome.
- The layout is Graphviz's: the bands' order and the edges' routes may move when
  the graph changes.
- The drawing area is 760 × 1108 mm, the 16 pages less their margins, so a
  poster that outgrows it at 7 pt must lose detail, not size.
