# Configuration

This document lists the settings of the API, which the environment sets, and
the constants that stay in the code, with the reason for each. Step 11.8 wrote
the inventory, step 11.9 moved the constants that the user chose to the
configuration (D70), and step 11.12 publishes those that partners see.

## Settings from the environment

`config/runtime.exs` reads these variables at startup, in every environment
and in releases. A variable replaces its default only when it is set, and an
invalid value stops startup with an error that names it.

| Variable | Controls | Default | Validation |
| --- | --- | --- | --- |
| `PORT` | The HTTP port | `4000` | Integer from 1 to 65535 |
| `PHX_HOST` | The public host of generated URLs and of the demo receiver, in production | `example.com` | — |
| `CORS_ALLOWED_ORIGINS` | Browser origins allowed by CORS, comma-separated | None | Exact `http` or `https` origins, without paths or wildcards |
| `HEALTH_CHECK_TIMEOUT_MS` | The time limit of the readiness check's query | `2000` | Positive integer |
| `PAGE_MAX_SIZE` | The largest page a client can request | `100` | Positive integer |
| `PAGE_DEFAULT_SIZE` | The page size when none is requested | `20` | From 1 to `PAGE_MAX_SIZE` |
| `SIGN_IN_URL` | The web client's page that receives sign-in links; the email verification page is its sibling | `http://localhost:5173/sign-in`; required in production | — |
| `MAIL_FROM` | The address that sends every email | `sign-in@localhost` | — |
| `DEMO_LINKS_ENABLED` | Whether the operators' demo links sign in (D65) | Off; on in tests | `true` or `1` |
| `PGHOST`, `PGUSER`, `PGPASSWORD`, `PGPORT` | The local database, in development and tests | `localhost`, `postgres`, `postgres`, `5432` | — |
| `DEV_DATABASE` | The development database's name, which `bin/requests` changes (D41) | `loyalty_engine_dev` | — |
| `DATABASE_URL` | The production database | Required in production | — |
| `ECTO_IPV6` | Whether the database connection uses IPv6 | Off | `true` or `1` |
| `POOL_SIZE` | The database connections in production | `10` | Positive integer |
| `SECRET_KEY_BASE` | The key of the endpoint's signatures, such as the CSRF token | Required in production | — |
| `RESEND_API_KEY` | The key of the email service | Required in production | — |
| `WEBHOOK_ENCRYPTION_KEY` | The key that encrypts the webhook secrets (D62) | Required in production | 32 bytes in Base64 |
| `CLIENT_IP_HEADER` | The header with the client's address behind a proxy, which the rate limits and the API keys' address ranges read | `fly-client-ip` in production; empty elsewhere, for the peer's address | A header name, or empty |

Since step 11.9 these settings tune behavior, each a positive integer in the
unit its name gives, with the value the code had as its default (D70):

| Variable | Controls | Default |
| --- | --- | --- |
| `SIGN_IN_LINK_VALIDITY_MINUTES` | How long an emailed sign-in link works | 15 |
| `INVITATION_VALIDITY_DAYS` | How long an invitation's link works (D51) | 7 |
| `SESSION_VALIDITY_DAYS` | How long a web session lasts, and its cookie | 60 |
| `PERSONAL_TOKEN_VALIDITY_HOURS` | How long a personal token lasts when it asks for no validity, since step 11.4 (D42) | 24 |
| `PERSONAL_TOKEN_MAX_VALIDITY_DAYS` | The most days a personal token may ask for in `expiresInDays`, since step 11.4 | 30 |
| `EMAIL_VERIFICATION_VALIDITY_MINUTES` | How long a member's email verification link works (D67) | 15 |
| `SIGN_IN_RATE_WINDOW_MINUTES` | The window of the limits on requests for links | 60 |
| `SIGN_IN_RATE_PER_ADDRESS` | The requests for links from one client address per window | 20 |
| `SIGN_IN_RATE_PER_EMAIL` | The requests for links for one email per window | 5 |
| `IMPORT_MAX_BYTES` | The largest file a partner can upload (D68) | 10000000 |
| `IMPORT_MAX_LINES` | The most lines of a file, without the blank ones | 50000 |
| `IMPORT_PROCESSORS` | The import pipeline's concurrent processors, which share the database pool | 4 |
| `IMPORT_BATCH_SIZE` | The rows the pipeline settles per batch | 100 |
| `IMPORT_POLL_INTERVAL_SECONDS` | How often an idle pipeline looks for rows when no notification wakes it, since step 11.7 | 30 |
| `WEBHOOK_CONCURRENCY` | The concurrent webhook deliveries | 10 |
| `WEBHOOK_JOB_RETENTION_DAYS` | How long finished delivery jobs stay (D62) | 7 |

The emails state each link's configured validity; the API's descriptions state
the defaults.

Tests ignore `HEALTH_CHECK_TIMEOUT_MS`, the page sizes,
`CORS_ALLOWED_ORIGINS`, `SIGN_IN_URL`, `MAIL_FROM`, `CLIENT_IP_HEADER`, and the
settings that tune behavior, and use fixed values.
`bin/requests` also reads `REQUESTS_DATABASE` and `REQUESTS_PORT`, which only
that script uses. [Development](DEVELOPMENT.md#configuration) explains how to
set them locally, and [the deployment](DEPLOYMENT.md) which ones Fly.io sets.

## Where each value lives

| Kind | Where it lives | Who reads it | Published to partners |
| --- | --- | --- | --- |
| A setting that varies per environment | `config/runtime.exs`, from a variable | Its module, with `Config.fetch!` | When it is part of the contract, such as the import limits |
| A value of the partners' contract | An attribute of the module that applies it, read through its context's facade | The domain, the API's reference, and `GET /api/v1/settings` | Yes |
| A rule of the domain | An attribute of the entity or use case that checks it, read through the facade when published | The domain, the OpenAPI document, and `GET /api/v1/settings` | Yes, when clients send the data it checks |
| A rule of the infrastructure | A private attribute of its adapter | That module only | No |

Rules of the domain do not vary per environment: changing one changes which
data is valid, may need a migration, such as a database check, and is a
decision. Rules of the infrastructure follow PostgreSQL or a storage format,
and internal details, such as pauses and retries, change in the code if ever.

## Constants in the code

The tables below list the values that the code fixes, grouped by what they
control, with the reason each stays there: a rule of the domain, a contract
published to partners, a limit that the database or a protocol imposes, or an
internal detail with no reason to change per environment. Step 11.8
recommended moving the others, and step 11.9 moved them.

### Rate limits

| Constant | Value | Controls | Reason to keep |
| --- | --- | --- | --- |
| [`Application` `clean_period`](../apps/loyalty_engine_api/lib/loyalty_engine_api/application.ex#L10) | 10 minutes | How often the rate limiter drops expired counters | internal |

### Imports

| Constant | Value | Controls | Reason to keep |
| --- | --- | --- | --- |
| [`ImportFile` `@max_line_bytes`](../apps/loyalty_engine/lib/loyalty_engine/imports/import_file.ex#L31) | 10,000 bytes | The longest line, which any valid record fits in | it bounds the decoder's memory per line, and valid values fit far below it |
| [`Pipeline` `batch_timeout`](../apps/loyalty_engine/lib/loyalty_engine/imports/pipeline.ex#L56) | 500 ms | How long a partial batch waits | internal |
| [`Pipeline` `resubscribe_interval`](../apps/loyalty_engine/lib/loyalty_engine/imports/pipeline.ex#L42) | 10 seconds | Broadway's wait before it resubscribes a producer | internal |
| [`ApplyRow` `@attempts`, `@pause_ms`](../apps/loyalty_engine/lib/loyalty_engine/imports/use_cases/apply_row.ex#L17-L18) | 3, 100 ms | The retries of a row after a conflict | internal |
| [`SettleRows` `@pause_ms`](../apps/loyalty_engine/lib/loyalty_engine/imports/use_cases/settle_rows.ex#L19) | 500 ms | The pause before settling a batch again | internal |
| [`ImportStore` `@rows_per_insert`](../apps/loyalty_engine/lib/loyalty_engine/imports/adapters/ecto/import_store.ex#L24) | 5,000 | The rows of one `INSERT` | PostgreSQL limits a statement's parameters |

### Webhooks

| Constant | Value | Controls | Reason to keep |
| --- | --- | --- | --- |
| [`DeliveryWorker` `max_attempts`, `@backoff_s`](../apps/loyalty_engine/lib/loyalty_engine/webhooks/adapters/oban/delivery_worker.ex#L9-L14) | 8 attempts over about 28 hours | The retries of a failed delivery | a contract that the partner API's reference publishes |
| [`WebhookClient` `@timeout_ms`](../apps/loyalty_engine/lib/loyalty_engine/webhooks/adapters/req/webhook_client.ex#L12) | 10 seconds | How long a partner has to answer | a published contract |
| [`DeliveryWorker` `timeout/1`](../apps/loyalty_engine/lib/loyalty_engine/webhooks/adapters/oban/delivery_worker.ex#L32) | 15 seconds | The job's time limit, above the client's | it follows the client's |
| [`Signature` `@tolerance_seconds`](../apps/loyalty_engine/lib/loyalty_engine/webhooks/signature.ex#L11) | 5 minutes | The clock skew a signed delivery tolerates | a published contract, which partners check too |
| [`ManageEndpoint` `@failure_status`](../apps/loyalty_engine/lib/loyalty_engine/webhooks/use_cases/manage_endpoint.ex#L33) | 503 | The status of the demo receiver's failures | demo only |
| [`DemoReceiver` `@max_body`](../apps/loyalty_engine_api/lib/loyalty_engine_api/demo_receiver.ex#L30) | 1 MB | The largest delivery the demo receiver reads | demo only |
| [`DemoReceiver.Inbox` `@keep`](../apps/loyalty_engine_api/lib/loyalty_engine_api/demo_receiver/inbox.ex#L14) | 50 | The deliveries the demo receiver keeps per partner | demo only |

### Rules of the domain and of the database

These stay in the code: changing them changes what the platform accepts, and
some have a database constraint with the same value.

| Constant | Value | Controls | Reason to keep |
| --- | --- | --- | --- |
| [`MovementRequest` `@max_amount`](../apps/loyalty_engine/lib/loyalty_engine/ledger/movement_request.ex#L50) | 1,000,000,000 | The largest amount of one movement | a rule of the ledger |
| [`ApiKey` `@max_allowed_ips`](../apps/loyalty_engine/lib/loyalty_engine/identity/api_key.ex#L51) | 20 | The address ranges of a key | a database check enforces it |
| [`ApiKey`](../apps/loyalty_engine/lib/loyalty_engine/identity/api_key.ex#L50), [`UserToken`](../apps/loyalty_engine/lib/loyalty_engine/identity/user_token.ex#L44), [`Partner`](../apps/loyalty_engine/lib/loyalty_engine/partners/partner.ex#L27), [`Program`](../apps/loyalty_engine/lib/loyalty_engine/ledger/program.ex#L28), [`Enrolment`](../apps/loyalty_engine/lib/loyalty_engine/members/enrolment.ex#L43) name lengths | 100 | The longest names | rules of the API's contract |
| [`Page` `@max_offset`](../apps/loyalty_engine/lib/loyalty_engine/infrastructure/page.ex#L12) | The largest bigint | The furthest page | PostgreSQL's limit |
| [`EncryptedBinary` `@version`, `@iv_bytes`, `@tag_bytes`](../apps/loyalty_engine/lib/loyalty_engine/infrastructure/encrypted_binary.ex#L19-L21) | 1, 12, 16 | The format of the encrypted secrets | a storage format |
| [`Outage` `@first_pause_ms`, `@longest_pause_ms`](../apps/loyalty_engine/lib/loyalty_engine/infrastructure/outage.ex#L10-L11) | 50 ms, 5 seconds | The waits while the database is unavailable | internal |
| [`seed_members` `@default_count`](../apps/loyalty_engine/lib/mix/tasks/loyalty_engine.seed_members.ex#L21) | 100 | The fake members the task creates | the task takes a count as its argument |

## What clients see

Since step 11.12 `GET /api/v1/settings` gives any authenticated caller, an API
key or a signed-in user, the API's limits in force, read from the modules that
apply them, so configured values are included (D71):

| Group | Attributes | Applied by |
| --- | --- | --- |
| `webhooks` | `maxAttempts`, `retryDelaysSeconds`, `responseTimeoutSeconds`, `signatureToleranceSeconds` | `Webhooks.DeliveryPolicy`, which the Oban worker, the HTTP client, and `Signature` read |
| `imports` | `maxBytes`, `maxLines`, `maxLineBytes` | `ImportFile`, with `IMPORT_MAX_BYTES` and `IMPORT_MAX_LINES` |
| `pagination` | `defaultSize`, `maxSize` | `Infrastructure.Page`, with `PAGE_DEFAULT_SIZE` and `PAGE_MAX_SIZE` |
| `movements` | `maxAmount` | `MovementRequest` |
| `apiKeys` | `maxAllowedIps` | `ApiKey` |
| `personalTokens` | `defaultValiditySeconds`, `maxValidityDays` | `ManagePersonalTokens`, with `PERSONAL_TOKEN_VALIDITY_HOURS` and `PERSONAL_TOKEN_MAX_VALIDITY_DAYS`, since step 11.4 |

It describes the API, not the caller: clients read it to adapt, and keep their
own choices, such as a view's page size, in their code. The partner API's
reference writes its webhook guide from the same policy, and its schemas take
a movement's largest amount and a key's most address ranges from the domain.
Its descriptions of the configured limits state the defaults and point to
`settings`, since the document is built at compile time. The longest names
and references stay written in each resource's schema.

Since step 11.4 the personal tokens' default and longest validity, 24 hours
and 30 days, are configuration too, and `settings` publishes them.
