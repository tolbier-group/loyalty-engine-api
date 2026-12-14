# Health use cases

The use cases of the `Health` capability, from its facade: who calls each one
and through which endpoint, what it checks, changes, and answers. Its A4 print
is [`health_use_cases.pdf`](health_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

`Health` is an operational capability rather than a business context: it
tells whether the API is ready to serve requests, which means that it can
query PostgreSQL now (D8). It owns no table, records nothing in the audit
log, and no other context calls it.

Its facade is `LoyaltyEngine.Health`. It depends only on `Infrastructure`, for
the repository and configuration, and exports nothing but its facade. Its one
port, `Health.Ports.DatabaseChecker`, is implemented by
`Health.Adapters.Ecto.DatabaseProbe`, which runs `SELECT 1`;
`config :loyalty_engine, LoyaltyEngine.Health, database_checker: ...` selects
it, and the tests replace it with a double.

Its endpoint, `GET /api/health`, is unversioned, where the platform probes it
(D42), and public: it needs no session or API key.

```mermaid
flowchart LR
  Platform[Fly.io health check]
  Tools[bin/requests, a person, a monitor]

  subgraph Health[Health]
    HLT1([HLT-1 Check readiness])
  end

  Platform --> HLT1
  Tools --> HLT1
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| HLT-1 Check readiness | The platform, tools, people | `GET /api/health` | `CheckReadiness` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Health.UseCases.*`, a port within `Health.Ports.*`, and an adapter within
`Health.Adapters.*`.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| HLT-1 | `CheckReadiness.call/0` | `DatabaseChecker` | `Ecto.DatabaseProbe.check/1` |

## HLT-1. Check readiness

The platform, a tool, or a person asks whether the API can serve requests,
and the API answers whether the database answers now.

- **Actor:** Fly.io's health check of the deployed machine; `bin/requests`,
  which waits for its throwaway server; a person or a monitor checking the
  service.
- **Entry points:** `GET /api/health`, in `LoyaltyEngineApi.Health.Controller`.
- **Facade:** `Health.check_readiness/0`.
- **Module:** `Health.UseCases.CheckReadiness`.
- **Ports:** `DatabaseChecker`, in `Ecto.DatabaseProbe.check/1`.
- **Trigger:** Fly.io checks the machine every 30 seconds, with a 5-second
  timeout, and a deploy replaces the machine only when the new one passes;
  `bin/requests` polls until its server is up; a person checks a deploy.
- **Input:** nothing from the caller. The time limit,
  `readiness_time_limit_ms`, comes from `HEALTH_CHECK_TIMEOUT_MS`, 2,000
  milliseconds by default, so it stays below the platform's timeout.
- **Output:** the facade gives `:ok` or `{:error, :unavailable}`, without HTTP
  details. The API answers `200` with `{"meta": {"status": "ok"}}`, or `503`
  with a `service_unavailable` error; both as `application/vnd.api+json` and
  with `Cache-Control: no-store`.
- **Preconditions:** none: the route needs no authentication.

```mermaid
sequenceDiagram
  participant C as Platform
  participant A as API
  participant H as Health
  participant P as DatabaseProbe
  participant DB as PostgreSQL

  C->>A: GET /api/health
  A->>H: check_readiness()
  H->>P: check(time_limit_ms)
  P->>DB: SELECT 1, in a task
  DB-->>P: one row
  P-->>H: :ok
  H-->>A: :ok
  A-->>C: 200, {"meta": {"status": "ok"}}
```

**Main flow:**

1. The router's `:api` pipeline accepts the request: no `Accept` header,
   `*/*`, `application/json`, or `application/vnd.api+json`.
2. The use case reads the configured adapter and time limit with
   `Infrastructure.Config.fetch!/2`, on each call, and passes the limit to
   the port as `check(time_limit_ms)`.
3. The probe runs `SELECT 1` through `Infrastructure.Repo` in a task, and
   waits for it at most the time limit, which bounds the wait for a free
   connection too.
4. The controller answers `200` with the readiness document, without a
   version, time, server name, or connection detail.

**Alternative flows and errors:**

- **Database unavailable:** the query fails, as when PostgreSQL is down or
  refuses the connection: `{:error, :unavailable}`, and the API answers `503`
  `service_unavailable`.
- **Too slow:** no answer within the limit, such as while the pool
  reconnects: the probe kills its task and gives `{:error, :unavailable}`,
  `503`.
- **An unsupported `Accept`,** such as `text/html`: `406`, before the use
  case runs.
- **`HEAD /api/health`** answers like `GET`, without a body.

**Postconditions:**

- Nothing changes: the check reads no table and records nothing.

**Example:**

```http
GET /api/health
```

```json
{"meta": {"status": "ok"}}
```

With the database unavailable, it answers `503`:

```json
{"errors": [{"status": "503", "code": "service_unavailable",
  "title": "Service Unavailable"}]}
```

**Tables and other contexts:**

- **Tables:** none; `SELECT 1` reads no table.
- **Other contexts:** none.
- **Review.** The route is public and unlimited: each request takes a
  connection of the pool for up to the time limit, so a flood of requests
  can delay the API's other queries. A rate limit, or answering from a
  recent result, would bound it.
- **Note.** A `200` means only that a query worked at that moment: it does
  not prove that the migrations are applied or that every operation works
  (D8).
- **Note.** A database outage answers `503` while the API itself runs, so a
  platform should not restart the API because of it (D8).
