# Loyalty Engine API

![Loyalty Engine](docs/images/logo.svg)

Loyalty Engine is a small multi-partner loyalty-points platform, built to learn
Phoenix and OTP. Partners, such as shops or brands, run loyalty programs with
their own point currency; their customers are enrolled as members with a
wallet, and every point they earn or redeem is recorded in an immutable
ledger. Operators run the platform across all partners.

The project has two parts:

- **The API**, this repository: an Elixir umbrella with a Phoenix JSON:API
  adapter over a domain application backed by PostgreSQL.
- **[The web client](https://github.com/tolbier/loyalty-engine-web)**: the
  browser app partners and operators sign in to.

This is an independent educational project. It is not affiliated with or
endorsed by any loyalty company.

![A partner user signs in by magic link, earns points for a member, imports a
file of customers and operations, reads the webhooks, and switches to the dark
theme](docs/images/demo.gif)

A tour of the web client as a partner user, recorded on a local server with
fictitious data: sign-in by magic link, an earn at the till, an import with
one failed row, the webhooks the demo receiver verified, and the dark theme.

## What is worth a look

- **A double-entry ledger.** Every earn, redemption, and reversal is an
  immutable transaction whose entries sum to zero, with a balance projected on
  each wallet, concurrent debits serialized by a conditional update, an
  idempotency key on every movement, and a read-only reconciliation that
  proves the projection matches the entries. Concurrency is tested with
  committed transactions, outside the test sandbox.
  [The ledger walkthrough](docs/LEDGER_WALKTHROUGH.md) follows each operation
  through the tables.
- **A Broadway import pipeline over PostgreSQL.** A partner uploads a JSON
  Lines file of customers and points operations; a custom producer feeds
  Broadway from the database, with demand, batches, and a watchdog, and each
  row ends imported or failed with its reason. [The imports walkthrough](docs/IMPORTS_WALKTHROUGH.md)
  follows a file step by step.
- **Signed webhooks delivered by Oban.** Each movement becomes a Standard
  Webhooks event, signed with the endpoint's encrypted secret, delivered with
  retries and backoff, guarded against requests to private addresses, and
  redelivered on demand.
- **Hexagonal contexts with enforced boundaries.** Members, Ledger, Identity,
  Partners, Audit, Webhooks, and Imports each expose a facade over ports and
  adapters; `Boundary` fails the compilation on a forbidden dependency, and
  each context keeps its tables in a PostgreSQL schema of its own.
- **Security, reviewed.** Sign-in by magic link, API keys that a partner can
  limit to address ranges, and an append-only audit log of every write.
  Roadmap [section 11](docs/REQUIREMENTS.md#11-review-the-application)
  reviewed the whole application and hardened it, with a pinned API reference
  under a Content Security Policy, filtered logs, and a quality gate that
  fails on vulnerable dependencies and on Sobelow's findings.

```mermaid
flowchart LR
  Web[Web client, React] -->|JSON:API, session cookie| API
  Partner[Partner's systems] -->|JSON:API, API key| API
  subgraph Umbrella[Elixir umbrella]
    API[loyalty_engine_api: Phoenix] -->|facades| Domain
    subgraph Domain[loyalty_engine: hexagonal contexts]
      Contexts[Members, Ledger, Identity, Partners, Audit] --> Imports[Imports: Broadway]
      Contexts --> Webhooks[Webhooks: Oban]
    end
  end
  Domain --> DB[(PostgreSQL, one schema per context)]
  Webhooks -->|signed events| Endpoint[Partner's webhook endpoint]
```

[The architecture](docs/ARCHITECTURE.md) details the applications, their
supervision, and each context.

## Highlighted decisions

The [design decisions](docs/DECISIONS.md) record the reasons behind every
choice; these show the project's engineering best:

- [D24][d24]: why the ledger is double entry, with a projected balance.
- [D27][d27]: how concurrent redemptions never overdraw a wallet.
- [D28][d28]: why every movement carries an idempotency key, kept forever.
- [D7][d7]: the ports, adapters, and compiler-checked boundaries.
- [D62][d62]: the webhooks' signature, retries, and delivery guarantees.
- [D68][d68]: one Broadway pipeline fed from PostgreSQL, not a queue.
- [D42][d42]: magic links for people and API keys for systems.

[d24]: docs/DECISIONS.md#d24-keep-a-double-entry-ledger-with-a-balance-projected-on-each-account
[d27]: docs/DECISIONS.md#d27-serialize-debits-with-a-conditional-update-and-leave-system-balances-unprojected
[d28]: docs/DECISIONS.md#d28-require-an-idempotency-key-on-every-points-movement-and-keep-it-forever
[d7]: docs/DECISIONS.md#d7-use-a-hexagonal-architecture-with-enforced-boundaries
[d62]: docs/DECISIONS.md#d62-notify-partners-of-movements-with-signed-webhooks-delivered-by-oban
[d68]: docs/DECISIONS.md#d68-import-a-partners-file-with-one-broadway-pipeline-over-postgresql
[d42]: docs/DECISIONS.md#d42-sign-people-in-with-magic-links-and-partner-systems-with-api-keys

## Main features

- **Members and wallets**: enrol a partner's customer, linked to a global
  member with a wallet holding a balance per program.
- **Points ledger**: earn, redeem, and reverse points as immutable, double-entry
  transactions, with per-wallet and per-partner history and a reconciliation
  check.
- **Partner dashboard**: the partner's programs and a summary of its activity.
- **Access**: passwordless sign-in by emailed magic link for people, and API
  keys for the partners' systems; every action records who acted.
- **Webhooks**: each earn, redemption, and reversal sends a signed event to the
  partner's endpoint, delivered and retried by Oban, with redelivery on demand
  and a built-in demo receiver.
- **Operator console**: every partner and member across the platform, partner
  onboarding, user management, platform totals, and an audit log of every
  write.
- **Documented contract**: OpenAPI references generated from the code, a public
  one for partners and an internal one with every operation.

## Links

| What | Where |
| --- | --- |
| The web app, private: access on request | <https://app.loyalty-engine.tolbier.com> |
| The API, its health check | <https://api.loyalty-engine.tolbier.com/api/health> |
| Partner API reference | <https://api.loyalty-engine.tolbier.com/api/docs> |
| Partner OpenAPI document | <https://api.loyalty-engine.tolbier.com/api/openapi>, and [`openapi.partner.json`](apps/loyalty_engine_api/openapi.partner.json) |
| Internal API reference, every operation, read only | <https://tolbier.github.io/loyalty-engine-api/> |
| Internal OpenAPI document | [`openapi.json`](apps/loyalty_engine_api/openapi.json) |
| The web client's repository | <https://github.com/tolbier/loyalty-engine-web> |
| The project board, with the roadmap's tickets | <https://github.com/users/tolbier/projects/1> |

## Documentation

Understand the project:

- [The project brief](docs/CHALLENGE.md): requirements, constraints, and the
  working agreement.
- [The roadmap](docs/REQUIREMENTS.md): the implementation steps and their
  progress.
- [The architecture](docs/ARCHITECTURE.md): structure, responsibilities,
  supervision, and behavior.
- [The data model](docs/DATA_MODEL.md): the tables and their invariants.
- [The printable data model](docs/data-model/data_model.md): the diagram,
  then every table, column, index, and rule, sheet by sheet, with review
  comments, also as [an A4 PDF](docs/data-model/data_model.pdf).
- [The architecture poster](docs/architecture/poster.pdf): the whole
  application, generated from the code, on 16 A4 pages to lay out 4 by 4,
  also as [one SVG](docs/architecture/poster.svg).
- [The use cases](docs/USE_CASES.md): the domain operations and their order.
- [The printable use cases](docs/use-cases/use_cases.md): what each context's
  facade offers, use case by use case, with its actors, entry points, flows,
  and errors, one document and A4 PDF per context:
  [`Members`](docs/use-cases/members_use_cases.md), also as
  [an A4 PDF](docs/use-cases/members_use_cases.pdf),
  [`Partners`](docs/use-cases/partners_use_cases.md), also as
  [an A4 PDF](docs/use-cases/partners_use_cases.pdf),
  [`Identity`](docs/use-cases/identity_use_cases.md), also as
  [an A4 PDF](docs/use-cases/identity_use_cases.pdf),
  [`Ledger`](docs/use-cases/ledger_use_cases.md), also as
  [an A4 PDF](docs/use-cases/ledger_use_cases.pdf),
  [`Webhooks`](docs/use-cases/webhooks_use_cases.md), also as
  [an A4 PDF](docs/use-cases/webhooks_use_cases.pdf),
  [`Imports`](docs/use-cases/imports_use_cases.md), also as
  [an A4 PDF](docs/use-cases/imports_use_cases.pdf),
  [`Audit`](docs/use-cases/audit_use_cases.md), also as
  [an A4 PDF](docs/use-cases/audit_use_cases.pdf), and
  [`Health`](docs/use-cases/health_use_cases.md), also as
  [an A4 PDF](docs/use-cases/health_use_cases.pdf).
- [The ledger walkthrough](docs/LEDGER_WALKTHROUGH.md): how each operation
  changes the tables.
- [The imports walkthrough](docs/IMPORTS_WALKTHROUGH.md): what happens to an
  uploaded file, with Broadway, step by step.
- [The design decisions](docs/DECISIONS.md): the reasons behind the design.

Run and operate it:

- [The local setup](docs/SETUP_LOCAL.md): run the API and the web client from
  scratch, and reset the database.
- [Development](docs/DEVELOPMENT.md): tests, quality checks, configuration, and
  calling the API by hand.
- [The configuration](docs/CONFIGURATION.md): the settings from the
  environment, and the constants that could join them.
- [The production setup](docs/SETUP_PROD.md): operate the deployed demo.
- [The deployment](docs/DEPLOYMENT.md): how the demo runs on Fly.io.

The applications and the request files have their own READMEs:
[`loyalty_engine`](apps/loyalty_engine/README.md),
[`loyalty_engine_api`](apps/loyalty_engine_api/README.md), and
[the HTTP requests](apps/loyalty_engine_api/requests/README.md).
