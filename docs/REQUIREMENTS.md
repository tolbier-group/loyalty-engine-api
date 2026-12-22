# Requirements and implementation roadmap

This roadmap translates [the project brief](CHALLENGE.md) into small,
verifiable steps. It describes intended behavior, not completed implementation.
Implementation steps remain unchecked until reviewed and verified.

## Objective

Build the API of a small loyalty-points platform. Members have wallets, and
every successful earn or redeem operation creates an immutable transaction.

```text
API clients
  -> HTTP REST; later Phoenix Channels
  -> loyalty_engine_api -> loyalty_engine -> PostgreSQL
```

## Required data and results

| Concept or rule | Expected result |
| --- | --- |
| Member | A participant, with one wallet in the initial model |
| Wallet | Its balance is consistent with the history and never negative |
| `earn` | A positive integer amount is added and recorded |
| `redeem` | A positive integer amount is spent and recorded |
| Insufficient balance | The redemption is rejected |
| Failed operation | No partial database changes remain |
| Retry with an idempotency key | The movement is not applied twice |
| Concurrent redemptions | Balance and ledger stay consistent |

## Roadmap

Sections 1 to 4 cover Sprint 1. Sections 5 to 9 cover Sprints 2 to 5, section 10
imports operations in bulk, section 11 reviews the whole application, sections
12 to 14 cover the product expansion of Sprint 6, real-time updates first,
section 15 hardens the platform for production, section 16 opens the public
demo, and section 17 absorbs load with asynchronous batch earning (D73). Each
section is refined before it starts, following the use cases and their order
decided in step 6.1. The GitHub Project's backlog orders the tickets of this
repository and of the web client together.

The key prefix of this roadmap is `BE`: tickets and commits of step 7.3 use
`[BE_7_3]`, and so do its test names. Commits before 2026-12-04 used
`[RM_X_Y]`, and test names did until 2026-12-13.

### 1. Define the foundation contract

- [x] **1.1** Create `docs/ARCHITECTURE.md` and `docs/DECISIONS.md`. Review the
  project guidance named in section 2.1 of the brief, record which decisions
  apply, and resolve conflicts. Include the brief's two different bootstrap
  descriptions: the umbrella in section 2 and the single application command
  in LE-001.
- [x] **1.2** Decide the health response, its status, and whether liveness and
  readiness are separate.
- [x] **1.3** Decide the environment variables, safe local defaults, and the
  allowed local CORS origins.

Acceptance: the decisions and their reasons are documented, without presenting
planned behavior as implemented.

### 2. Prepare the backend

- [x] **2.1** Review the generated umbrella: the one-way dependency, the absence
  of HTML, assets, and LiveView views, the generated defaults to keep or
  remove, and the installed Elixir, OTP, and Phoenix versions. Configure the
  `Boundary` library according to decision D7.
- [x] **2.2** Make local configuration environment-driven, including the
  database connection and `.envrc.example`. Review the committed development
  and test secrets, and verify local PostgreSQL with Docker Compose.

Steps 2.3 to 2.9 come from the review of this section.

- [x] **2.3** Make the domain boundary check calls into the API application, and
  document that each boundary exports its root module while `Repo` stays
  internal.
- [x] **2.4** Remove persistence knowledge from the API application: its
  `ecto_repos`, the Ecto steps of its test alias, and `phoenix_ecto`.
- [x] **2.5** Move the sandbox setup of the test helpers into `DataCase`, and
  test the error renderer without a database connection.
- [x] **2.6** Give each runtime setting one source: drop the overridden test
  HTTP port, validate `POOL_SIZE`, and isolate the configuration tests from it.
  Revise D9.
- [x] **2.7** Remove the Telemetry supervisor, which measures and reports
  nothing, and its dependencies. Revise D10.
- [x] **2.8** Remove the unused generated examples from configuration and code,
  and make the test-support documentation describe its behavior.
- [x] **2.9** Remove the fixed Docker Compose container name, so isolated
  Compose projects can run at the same time.

Acceptance: from a clean checkout, the documented commands start PostgreSQL,
run the tests, and start the API. No real credentials are committed. The review
steps meet their own acceptance criteria in their tickets.

### 3. Expose the health endpoint

- [x] **3.1** Implement `GET /api/health` test first, with an API integration
  test and no secrets or internal diagnostics in the response.
- [x] **3.2** Configure local CORS test first, according to step 1.3.

Acceptance: the endpoint returns the agreed JSON and status, and only the
configured origins are allowed by CORS.

### 4. Establish the quality baseline

- [x] **4.1** Complete the setup, formatter, and test documentation, review the
  `.gitignore` files, and add the single quality command of decision D6, with
  compilation with warnings as errors, a format check, strict Credo, Dialyzer,
  and tests with domain coverage. Run it in a minimal CI workflow with
  PostgreSQL.

Acceptance: the checks pass locally and in CI, and the README explains
prerequisites, configuration, and startup.

### 5. Add members and wallets

- [x] **5.1** Decide the Member and Wallet fields, constraints, response shapes,
  errors, and pagination. Start `docs/DATA_MODEL.md`. Also decide the context
  limits and who owns a transaction across contexts (D7), the JSON:API error
  format and content negotiation (D4, D8), and the shared `json_api/` code.
- [x] **5.2** Create members with their wallets in the domain, with migrations,
  constraints, and tests.
- [x] **5.3** Query members and wallets through the domain's public API.
- [x] **5.4** Expose member creation, listing, details, and wallet endpoints
  with API integration tests.
- [x] **5.5** Review the architecture of the whole project with the first
  persisted context, with `/roadmap-review RM*`, which also covers the code of
  sections 2 and 3: check that the ports, adapters, layout, and conventions of
  decisions D7 and D13 to D14 still help, and simplify those that only add
  ceremony.
- [x] **5.6** Make the wallet API independent of one wallet per member: expose
  `GET /api/wallets/:id` and the `GET /api/members/:id/wallets` collection, and
  rename the member's relationship to `wallets`, while the domain keeps one
  wallet per member.
- [x] **5.7** Fix the input edge cases found in the 5.5 review: validate the
  name length in code points as the database does, reject page offsets that
  do not fit in a bigint, and check the request media type before the body is
  parsed, so each gets a `422`, `400`, or `415` instead of a `500` or a wrong
  status.
- [x] **5.8** Simplify the wiring of ports and adapters: one configuration key
  and one Mox double per adapter instead of per port, a shared
  `Infrastructure.PublicId.cast/1`, and the wallet's `member_id` type in
  `Loyalty.Wallet`.
- [x] **5.9** Update the documentation that the 5.5 review found outdated: the
  `Infrastructure.Config` moduledoc, the planned design in
  `docs/ARCHITECTURE.md`, and a roadmap note that member emails are public
  until authentication exists.
- [x] **5.10** Check the D13 test type tags by parsing each test file, so every
  test module needs its own `@moduletag` and text inside strings does not
  count.

Acceptance: a member created through the API is persisted with a wallet and
listed. Invalid input gets a predictable error.

### 6. Build the points ledger

- [x] **6.1** Define the actors and the use cases of the loyalty domain in
  `docs/USE_CASES.md`: for each one, its actor, flow, business rules, errors,
  and the ledger entries it produces. Order them by the domain knowledge each
  adds, core first, and map each to the roadmap step that implements it.
  Adjust the later steps if the order changes them.
- [x] **6.2** Decide the double-entry model: member and system accounts per
  program, transactions with entries that sum to zero per currency, and the
  balance strategy, derived from the entries or a transactional projection.
- [x] **6.3** Rename the `Accounts` context to `Members`, before step 6.7
  adds the ledger's `accounts` table (D24), so `account` keeps only its
  double-entry meaning: modules, folders, configuration keys, Mox doubles,
  boundaries, tests, and documentation.
- [x] **6.4** Rename the `Loyalty` context to `Ledger`, before step 6.7 adds
  the ledger's tables (D24), so the context is named after what it holds:
  wallets, accounts, transactions, and entries.
- [x] **6.5** Decide the concurrency and locking strategy.
- [x] **6.6** Decide the idempotency-key scope, retention, and
  duplicate-response semantics, and add its header to the allowed CORS headers
  (D9).
- [x] **6.7** Model immutable transactions, entries, and accounts with their
  database constraints.
- [x] **6.8** Implement atomic, idempotent earn operations.
- [x] **6.9** Implement atomic, idempotent redemptions that reject insufficient
  balance.
- [x] **6.10** Implement reversals as compensating transactions.
- [x] **6.11** Verify retries, partial failures, and concurrent redemptions
  against PostgreSQL.
- [x] **6.12** Reconcile the ledger: check that the entries sum to zero and
  that the balances match them.
- [x] **6.13** Expose earn, redeem, and reversal as action endpoints, a
  transaction endpoint, and the wallet's balances as accounts, with API
  integration tests.
- [x] **6.14** Expose the paginated transaction history of a wallet.
- [x] **6.15** Reject entries appended to a transaction committed earlier, in
  the database, as the RM6 review found.
- [x] **6.16** Cap the amount of a movement with a business limit, so amounts
  and balances never overflow the database integers.
- [x] **6.17** Align request validation with the database: count lengths in
  code points and reject NUL characters in text fields.
- [x] **6.18** Remove the redundant queries of the reversal and of a reused
  idempotency key from the write path.
- [x] **6.19** Share one parse rule between the movement and reversal
  requests.
- [x] **6.20** Share the construction of invalid attribute errors between the
  API controllers.
- [x] **6.21** Group the Ledger use cases and ports in folders by capability:
  wallets, movements, transactions, and reconciliation (D37).
- [x] **6.22** Reject NUL characters in the member's name and email, so a
  member registration never fails on insert.
- [x] **6.23** Configure one adapter key and one Mox double per port in
  Ledger and Members, so each use case depends only on its port (D38).
- [x] **6.24** Organize the HTTP request files by use case: one folder per
  context and capability and one file per use case with all its scenarios.
- [x] **6.25** Describe the API with an OpenAPI document generated from the
  code, served with a Scalar UI, and checked against the HTTP responses.
- [x] **6.26** Run the request files with `mix requests` against a throwaway
  server and database, locally and in CI, with body assertions on balances and
  replays.
- [x] **6.27** Show the API reference at `/api/docs` once, by mounting Scalar
  on an element that its script does not mount itself on.

Acceptance: all initial business rules in section 4 of the brief are verified
through the domain and the API, and the ledger reconciles.

### 7. Identity and access

One identity for people, with roles, and API keys for partner systems. The web
client is one app with a section per role, on a domain of its own shared with
the API, so the session lives in an `HttpOnly` cookie. This replaces the
separate sign-in of each client planned in step 6.1.

- [x] **7.1** Use the user's domain, `tolbier.com` at cdmon, for the project,
  and record its registrar, renewal, planned hosts, and DNS in
  `docs/DEPLOYMENT.md`.
- [x] **7.2** Decide identity and access: the actors, which are operators,
  partner users, members, and partner systems; users and their roles;
  sign-in with magic links; the session cookie on the shared domain, bearer
  tokens for tools, and CSRF protection; API keys for partner systems; how a
  partner enrols its customers as global members by customer reference and
  verified email; the visibility of member emails; API versioning; and the
  email provider.
- [x] **7.3** Version the API under `/api/v1`, updating the requests files
  and the OpenAPI document. The unversioned `/api` routes keep answering
  during the transition, so the deployed web client works until its step 4.1
  moves to `/api/v1`.
- [x] **7.4** Serve the API at `api.` of the domain on Fly.io with its
  certificate, and allow the web client's origin with credentials. Retire the
  unversioned `/api` routes once the web client's step 4.1 is deployed.
- [x] **7.5** Add users and sign-in with magic links: the session cookie,
  personal tokens for tools, an endpoint with the current user and roles, and
  email delivery with a local mailbox in development.
- [x] **7.6** Add partners, their programs, and their users, scoping every
  ledger query and operation to the user's partner (D45), and list the
  partner's programs with their currency at `GET /api/v1/programs`, so
  clients choose a currency instead of typing it. Tasks create partners with
  their first program and their users; anonymous callers act as the demo
  partner until step 7.9.
- [x] **7.7** Let a partner enrol a customer by customer reference and email,
  linked to the global member with that email, with a notice by email, and
  list only its customers and the accounts of its programs (D46).
- [x] **7.8** Let a partner user create, list, and revoke API keys for the
  partner's systems, stored as hashes, and authenticate the partner's routes
  with them (D47).
- [x] **7.9** Require authentication on every endpoint except the health
  check and the API reference, closing the public write access of the demo,
  with authorization tests per role, security schemes in the OpenAPI
  document, and credentials seeded by `mix requests`.
- [x] **7.10** Give operators the global views of partners and members at
  `/api/v1/operator/partners` and `/api/v1/operator/members`, with their
  detail: each partner's programs and number of members, and each member's
  enrolments and balances in every program, for operators only (D49).
- [x] **7.11** Summarize a partner's activity for its dashboard at `GET
  /api/v1/activity`: members, points earned, redeemed, and outstanding per
  program, net of reversals, and the 10 latest transactions, scoped to the
  partner (D50).
- [x] **7.12** Install `libsctp1` in the release image, so `eval` and `rpc`
  commands on Fly.io stop warning that `libsctp.so.1` is missing, and add a
  fake members seed and the local and production setup guides.
- [x] **7.13** Let an operator create a partner, its first program, and its
  first partner user, who gets an invitation email with a magic link (D45,
  D51).
- [x] **7.14** Let partner users invite their colleagues by email.
- [x] **7.15** Group the `Ledger` and `Identity` ports by client, as D46
  does for `Members`, and name each callback after what it returns (D56).
- [x] **7.16** Include in the activity summary the wallets of the accounts
  its latest transactions touch, each with its member, so a client links a
  transaction to its member (D50); the web client's step 5.7 needs it.
- [x] **7.17** Let an operator act for a partner they choose on the partner
  routes, with `X-Partner-Id`, instead of the demo partner, and record on every
  transaction the user or API key that recorded it, and on every API key the
  users who created and revoked it (D52).
- [x] **7.18** Summarize the whole platform for operators at `GET
  /api/v1/operator/summary`: partners, members, and points earned, redeemed,
  and outstanding per program; any partner's activity is step 7.11's endpoint
  with `X-Partner-Id` (D53).
- [x] **7.19** Let operators search members by a part of their email, in any
  case, with `filter[email]` in their view of every member (D54).
- [x] **7.20** Let operators run the ledger reconciliation (D34) and read its
  discrepancies with `GET /api/v1/operator/reconciliation` (D55).
- [x] **7.21** Keep an append-only audit log of every write of users and API
  keys, recorded with its change in one transaction, who did what for which
  partner and when, and let operators read it (D57).
- [x] **7.22** Require operators to name the partner they act for: a partner
  route without `X-Partner-Id` answers `400` `partner_required` to an
  operator, instead of acting for the demo partner (D52).
- [x] **7.23** Record each audit entry's details as they were when it
  occurred: the member, amount, currency, and program of a movement, the
  member of an enrolment, the name of an API key or personal token, and the
  partner and first program of an onboarding (D57).
- [x] **7.24** List the users of a partner, with `GET /api/v1/users`, for
  its users and for an operator acting for it (D59).
- [x] **7.25** Filter the operator's members by partner, with
  `filter[partner]` on `GET /api/v1/operator/members`, alone or with
  `filter[email]`, keeping both in the pagination links.
- [x] **7.26** List a partner's transactions, a page at a time, newest
  first, with `GET /api/v1/transactions`, for its users, its API keys, and
  an operator acting for it, each with its kind, points, and member, ordered
  by date and then by id so the pages are stable.
- [x] **7.27** Include in `GET /api/v1/transactions` each transaction's
  member as the partner enrolled them, with their customer reference and
  name, so a client can name the member without another request.

Acceptance: a partner reaches only its own programs, customers, and ledger,
through a signed-in user or an API key; an operator sees every partner; and an
unauthenticated request is rejected.

### 8. Notify partners with webhooks

- [x] **8.1** Decide the webhook events, payloads, signing, delivery
  guarantees, and retry policy, and whether durable jobs such as Oban are
  warranted.
- [x] **8.2** Enqueue the deliveries in the same database transaction as the
  movement, and deliver them under supervision.
- [x] **8.3** Let a partner's users, and operators acting for it, set its
  endpoint and rotate its secret, and let them and its API keys list its
  events with their attempts and redeliver a failed event (D62).
- [x] **8.4** Verify retries, failures, duplicates, and signature checks.
- [x] **8.5** Add a simple demo receiver, standing in for a partner's
  server, at every partner's endpoint until it sets its own: it takes our
  deliveries, checks their signature, answers 2xx or a chosen failure, and
  lists what it received, so the demo shows webhooks arrive without a real
  partner; the endpoint's `demoReceiver` attribute switches it on and off.
- [x] **8.6** Publish a partner API reference apart from the internal one,
  at `/api/docs`: an OpenAPI 3.1 document with the health check, only the
  operations a partner's API key reaches, and the webhooks it receives, with
  a guide to their events and payload, signature, answer, retries,
  duplicates, order, and secret; the internal document, with every
  operation, is served only in development, at `/dev/api/docs`.
- [x] **8.7** Create each partner's webhook endpoint, at the demo receiver,
  when the partner is registered, and backfill the existing partners, so no
  read inserts one: no movement or `GET` creates it, a partner's own URL
  cannot be overwritten by a concurrent first read, and only a disabled
  endpoint skips an event; the tests' demo endpoint seed and the `PUT`'s
  `201` go away.
- [x] **8.8** Serve the demo receiver's deliveries only to the partner's
  users, API keys, and operators acting for it, under `/api/v1`, instead of
  to anyone who knows the partner's id; the signed `POST` stays as it is.
- [x] **8.9** Keep a delivered event delivered when an overlapping attempt
  fails after it: read the status under the event's lock and record every
  attempt without demoting `delivered`.
- [x] **8.10** Harden the demo receiver: answer `413` to a body over its
  limit, and a read error explicitly, instead of crashing, and count
  arrivals only for a simulated failure with `times`, so its memory stays
  bounded.
- [x] **8.11** Keep Ecto out of the HTTP application, with
  `Webhooks.put_endpoint` returning field error codes as the ledger's
  requests do, and answer the documents' common errors, a wrong type and a
  client-generated id, once in `JsonApi.Response` instead of in each
  controller.
- [x] **8.12** Move the double-entry rules out of `LedgerStore` into the
  ledger's domain: a movement's signed amounts and a reversal's opposite
  entries and balance changes, as pure functions with their own tests; the
  adapter keeps the database transaction and its locks (D27).
- [x] **8.13** Remove `latestTransactions` from the partner's activity
  summary, which no client reads since the web's step 7.15 pages the
  partner's transactions, with its port call, schema, and tests, and update
  D50.
- [x] **8.14** Remove the last `Ecto.UUID` from the HTTP application: its
  specs name its own id types, and the ids it makes, for a demo delivery and
  for an audit subject recorded each time, come from one helper of its own.
- [x] **8.15** Remove the unused `LoyaltyEngine.SqlConstraints` import that
  makes the core's tests warn.
- [x] **8.16** Let `Audit` record an action each time it happens, with a
  subject `{type, :each_time}` whose id the audit context makes, so the
  controllers no longer make ids to get past its once-per-subject rule;
  `JsonApi.ResourceId` stays only for the demo receiver.
- [x] **8.17** Let a partner delete a revoked API key for good with
  `POST /api-keys/:id/archival`, which archives it: it leaves every list,
  while the transactions it moved still name it, and the audit log records
  `api_key_archived`.
- [x] **8.18** Publish the internal API reference, read only, on GitHub
  Pages: a Scalar page over the exported `openapi.json`, which a workflow
  publishes after each merge that changes it, and update D63.
- [x] **8.19** Gather the project's links in the README: the web app, the
  API, the partner and internal API references and their OpenAPI documents,
  the local server's, and the web client's repository.
- [x] **8.20** Let any operator list, invite, and revoke operators through
  the API, never revoking themselves, so the platform always keeps one,
  ending a revoked operator's sessions and tokens, recording each user's last
  sign-in, and auditing each change (D64).
- [x] **8.21** Let the release console make and delete an operator's
  permanent demo link, which signs in any number of times while
  `DEMO_LINKS_ENABLED` is on, storing only its hash and auditing each
  sign-in (D65).
- [x] **8.22** Document `DEMO_LINKS_ENABLED` with the other settings, and
  `WEBHOOK_ENCRYPTION_KEY` with the other secrets in the architecture.
- [x] **8.23** Simplify the README to what the project does, its main
  features, its links, and its documents, and move the development guide to
  `docs/DEVELOPMENT.md`.
- [x] **8.24** Show the web client's Loyalty Engine logo at the top of the
  README, and link the project board from it.
- [x] **8.25** Let the demo receiver fail a percentage of the deliveries at
  random, set with `demoFailureRate` on the webhook endpoint, to try the
  retries by hand (D66).
- [x] **8.26** Allow `PUT` in the CORS policy, so the web client sets the
  webhook endpoint, which the browser blocked since step 8.3.

Acceptance: a partner receives each confirmed movement at least once, with a
verifiable signature, and a failed operation notifies nothing; it manages its
endpoint and sees and redelivers its failed events. Only the partner, its keys,
and its operators read what the demo receiver took, and no read writes.

### 9. Serve members

- [x] **9.1** Decide what a signed-in member can do on their own: their
  balances in every program, their history, and whether they link the
  memberships that partners enrolled with another email.
- [x] **9.2** Add the member's own balances and movements, `GET /me/wallets`
  and `GET /me/transactions` (D67).
- [x] **9.3** Let a member sign in: register their user when they request a
  link, and link the member to the user with that email at sign-in (D67).
- [x] **9.4** Let a member add another email, `POST /me/emails`, and verify
  it, `POST /email-verifications`, to link the member enrolled with it
  (D67).
- [x] **9.5** Link a member through one Identity function and its own port,
  shared by `SignIn` and `VerifyEmail`, so verifying no longer depends on
  `SessionStarter` and a repeat sign-in neither inserts nor reloads a link.
- [x] **9.6** Let `Ledger.list_member_transactions` return each movement's
  signed amount and program, so the JSON only renders them, and order the
  member's balances by account, oldest first.
- [x] **9.7** Store the verification email as `text`, check that it is present
  exactly for `email_verification` tokens, and delete expired verification
  tokens when a new one is created.
- [x] **9.8** Validate an email in one `User` step shared by registration and
  `AddEmail`, and drop `User.email_format/0`.
- [x] **9.9** Replace `RequireMember` and `RequireOperator` with one
  `RequireRole` plug, and build the `429` answer once in `Throttle`.

Acceptance: a signed-in member sees their balances and history in every
program, and nothing of other members.

### 10. Import operations in bulk

A partner uploads a JSON Lines file, one JSON object per line, from the web
client or with an API key: first its customers, then the operations on them.

```json
{"record":"customer","customerReference":"C-123","name":"Ada Lovelace","email":"ada@example.com"}
{"record":"operation","customerReference":"C-123","operationId":"op-001","type":"earn","currency":"PRM","amount":500,"externalReference":"order-42"}
```

PostgreSQL keeps every row and its outcome, and one supervised Broadway
pipeline, with its own GenStage producer, processes the pending rows at the
pace the database allows.

- [x] **10.1** Record the decision (D68): the file's format and limits, the
  states of an import and its rows, the pipeline's supervision and recovery, and
  why Broadway rather than Oban, which keeps the webhooks. Add its use case.
- [x] **10.2** Accept a file, `POST /api/v1/imports`, from a partner's user, an
  operator managing the partner, or an API key: store its rows as pending and
  answer `202`. Reject the whole file when a line is not a valid record, a
  customer comes after an operation, or it exceeds 10 MB or 50,000 lines.
- [x] **10.3** Add the pipeline and apply the customers: enrol an unknown one
  without sending a notice, and update only the name of a known one, failing
  the row with `email_mismatch` when its email differs. A failed row does not
  stop the others.
- [x] **10.4** Apply the operations through the Ledger, once all the customers
  of their file are settled and in order for each customer. The partner's
  `operationId` is the idempotency key, so uploading a file again duplicates
  nothing. An operation on a customer that is neither enrolled nor enrolled by
  the file fails with `unknown_customer`. An applied operation's row keeps its
  transaction.
- [x] **10.5** Expose the imports, `GET /api/v1/imports` and
  `GET /api/v1/imports/:id`, with their progress, and an import's rows,
  `GET /api/v1/imports/:id/rows`, of any status or of one, a page at a time:
  each with its line, customer, and data, the reason when it failed, and the
  transaction of an applied operation.
- [x] **10.6** Send one `import.completed` webhook when an import ends, with its
  totals, instead of one webhook per operation.
- [x] **10.7** Verify the recovery: stop the pipeline halfway through a file and
  check that it ends without losing or duplicating an operation, and that the
  ledger reconciles.
- [x] **10.8** Document the imports step by step, with their data model and
  sequence diagrams. Done after step 10.3; the later steps keep it current.
- [x] **10.9** Keep each row's outcome through a crash or an outage: store a
  failed one before the customer's next row runs, so a rejected redemption is
  not applied on a second try, and wait for an unavailable database instead of
  failing the row with `internal_error`. Amend D68.
- [x] **10.10** Bound the memory of reading a file: read it a line at a time,
  stopping at the first invalid line or over the limit, and before the
  transaction of the audit log opens.
- [x] **10.11** Recover the rows of a pipeline process that dies alone, whose
  producer goes on excluding them as in flight: start the whole pipeline again.
- [x] **10.12** Keep the progress of an import as two counters in `imports`,
  updated as its rows settle, instead of counting its rows at each read.
- [x] **10.13** Look up only the public id of an operation's wallet, without
  loading its accounts and programs.
- [x] **10.14** Delete only the recovery test's own rows when it ends, and tidy
  the comments and module documentation that the review found misplaced.
- [x] **10.15** Limit the length of a line of an import file to 10,000 bytes, and
  reject a file with a longer one, naming the line, so that a single line of
  intricate JSON cannot take much memory either.
- [x] **10.16** Cut the queries of an operation of an import: load no transaction
  back when only its id is needed, insert its entries together, and read the
  customer with their enrolment in one query.

Acceptance: a partner uploads a file and is answered at once, every row ends
applied or failed with its reason, neither a crash nor a repeated upload applies
an operation twice, and a crash changes no outcome.

### 11. Review the application

A general review of the application, its data model, and its use cases. It grows
with a step for each improvement that the review finds.

- [x] **11.1** Remove the email of an enrolment, which repeats its member's, and
  read the member's instead. Amend D46.
- [x] **11.2** Rename `Identity.MemberLink` to `UserMember`, after its table,
  `user_members`.
- [x] **11.3** Give each API key an optional allowlist of client addresses,
  IPv4 or IPv6 CIDR ranges, set when it is created and editable later: a key
  with one authenticates only from those addresses, and from any other answers
  `403`. Amend D47.
- [x] **11.4** Make personal tokens expire, 24 hours after they are created by
  default and at most 30 days, as the user asks, and existing tokens 24 hours
  after the migration. An expired token never authenticates, and the list
  shows when each expires. Both values are configurable and published in
  `GET /api/v1/settings`. Amend D42.
- [x] **11.5** Require the creator of an API key: delete for good the keys
  without one, made before step 7.17, with the imports and transactions they
  recorded and what depends on them, adjusting the member balances, and make
  `created_by_user_id` not null. Amend D52, D29, and D58.
- [x] **11.6** Stop async tests from deadlocking on the unique index of the
  users' emails: tests that run at once register the same emails, such as
  `ada@acme.com` and `op@example.com`, in different orders. Give each test its
  own emails.
- [x] **11.7** Wake the import pipeline with PostgreSQL's `LISTEN`/`NOTIFY`
  instead of polling every second: a new import notifies in the transaction
  that stores its rows, the producer fetches at once, and a slow poll stays as
  a fallback. Amend D68.
- [x] **11.8** Inventory the constants in the code that could move to the
  configuration, with a default and an environment variable: their module,
  value, meaning, and whether to move them, in a document for the user to
  choose from.
- [x] **11.9** Move the constants that the user chose in step 11.8 to the
  configuration, read in `config/runtime.exs` from environment variables with
  their current values as defaults, validated, and documented. The emails
  state the configured validities and the API's descriptions the defaults.
  Record the decision.
- [x] **11.10** Move each table to a PostgreSQL schema named after its context,
  `members`, `ledger`, `identity`, `partners`, `audit`, `webhooks`, and
  `imports`, and drop the prefixes that repeat it, such as `webhooks.events`
  for `webhook_events` and `imports.rows` for `import_rows`. Oban's tables move
  to an `oban` schema, and only `schema_migrations` stays in `public`. Record
  the decision.
- [x] **11.11** Allow `PATCH` in the CORS policy, so the web client can send
  the `PATCH /api/v1/api-keys/:id` of step 11.3. Amend D47.
- [x] **11.12** Publish the API's limits in force, read from the constants and
  settings that apply them, in `GET /api/v1/settings` for any authenticated
  caller: the webhooks' delivery policy, the import limits, the page sizes, a
  movement's largest amount, and a key's most address ranges. Write the
  reference's webhook guide and those OpenAPI limits from the same values.
  Record the decision.
- [x] **11.13** Organize `config/runtime.exs` by area, without changing what
  it configures: the helpers first, with one way to fix a setting in tests,
  then one section per area, with one block per module and what production
  alone requires inside its section. Stop startup when a required production
  variable is set but empty.
- [x] **11.14** Stop treating the demo partner as special, a vestige of the
  sections before operators: a user who is not an operator and belongs to no
  partner, such as a member, answers `403` on the partner routes instead of
  acting for the demo partner, and the fake members' seed enrols them for the
  partner it is given. The demo partner stays as an ordinary partner. Amend
  D45, D48, and D60.
- [x] **11.15** Update the dependencies with security advisories, `mint`,
  `hpax`, `decimal`, and `phoenix`, and fail the quality gate on any advisory
  with `mix hex.audit`, so CI catches the next one. Amend D6.
- [x] **11.16** Refuse webhook URLs whose host resolves to a private,
  loopback, link-local, or otherwise reserved address, when the endpoint is
  set and again when each delivery connects, so a partner cannot probe the
  platform's internal network through its deliveries' errors. Amend D62.
- [x] **11.17** Keep only verified deliveries in the demo receiver's inbox:
  one whose signature does not verify answers `401` without being recorded,
  so anyone cannot fill a partner's inbox with forged deliveries. Amend D62.
- [x] **11.18** Check that a client cannot forge the `Fly-Client-IP` header
  that `ClientAddress` trusts, through Fly.io's proxy with its echo app
  `debug.fly.dev`, and record the result and how the API keys' address
  ranges depend on it. Amend D47.
- [x] **11.19** Stop reading the body of a webhook delivery's answer at its
  first chunk, keeping only its status, so an endpoint that answers an
  endless body cannot exhaust the API's memory. Amend D62.
- [x] **11.20** Pin the API reference's Scalar script to an exact version with
  Subresource Integrity, and send a Content Security Policy on the docs pages,
  so a compromised package or CDN cannot act with a visitor's session.
- [x] **11.21** Fail the quality gate on a dependency with a known advisory,
  filter secret parameters, such as tokens and keys, from the logs, and
  document that the sign-in throttle counts on each machine. Amend D6 and D47.
- [x] **11.22** Write the README for readers of the portfolio: what the
  platform does, what is worth a look, an architecture diagram, a short video
  or GIF of the demo, and links to a few highlighted decisions.
- [x] **11.23** Keep one checks comment in the issue that a pull request
  closes: a workflow updates it each time a run of the pull request, or after
  the merge a run of `main`, is requested or completes, with every check's
  outcome and link, so the ticket shows them without opening the pull
  request. Amend D15.
- [x] **11.24** Publish the printable data model under `docs/data-model/`: one
  document, sheet by sheet, of every table, column, index, and rule, with its
  review comments checked against the current model, and the draw.io diagram
  updated, printed together as one A4 PDF in the order of the first prints.
- [x] **11.25** Check in the test suite that the printable data model matches
  the migrated database: every table, column, index, constraint, and trigger
  of the documented schemas appears in `docs/data-model/data_model.md` with
  its type, nullability, and key, nothing documented is missing from the
  database, and the draw.io diagram shows every table with its columns, so a
  migration that changes the model fails the checks until the document
  follows.
- [x] **11.26** Publish the printable use cases of the `Members` context
  under `docs/use-cases/`, the first of a document by context: each use case
  with its actor, entry points, facade functions and use case module,
  preconditions, main and alternative flows, errors, postconditions, tables,
  and effects on other contexts, with a Mermaid diagram of the context and a
  sequence diagram of each use case, in a document of its own,
  `members_use_cases.md`, listed by an index that says how to read it, and
  printed as an A4 PDF like the data model, each use case on two pages at
  most, with its trigger, input, output,
  and an example request; and check in the test suite that every
  module and function it cites exists and that every public function of the
  facade belongs to a use case.
- [x] **11.27** Record the audit log from the use cases instead of the
  controllers, starting with `Members`: each facade function that changes
  state takes its actor, of one shared type, a user, an API key, or a system
  actor declared with a fixed id for its job or task, such as the seed, and
  its whole use case runs as the change that the audit log records in the
  same transaction, with its partner, subject, and details, so enrolling and
  renaming a member are recorded whatever calls them. A test lists the
  facade functions that change state and checks that each takes the actor.
  Amend D57.
- [x] **11.28** Record the `Ledger` actions from its use cases: earning,
  redeeming, and reversing, with the details that the transactions
  controller builds now, so the controller no longer fetches the member to
  describe a movement. A port of the ledger, bridged to `Members`, reads the
  member's email, and an import's operations are recorded too, as its actor.
- [x] **11.29** Record the `Identity` and `Partners` actions from their use
  cases: creating and revoking personal tokens, creating, restricting,
  revoking, and archiving API keys, inviting and revoking operators,
  onboarding a partner, and inviting a user, and onboard from a release as
  the system actor `release`.
- [x] **11.30** Record the `Webhooks` and `Imports` actions and the sign-in
  with a demo link from their use cases, and each member that an import
  enrols or renames with the import's actor, and remove `AuditTrail` from the
  API, so no controller records the log. Replace D57 with a decision that
  records every change from its use case (D74).
- [x] **11.31** Publish the printable use cases of the `Partners` context,
  `partners_use_cases.md`, as 11.26 did for `Members`: each use case module
  with its facade functions, diagrams, trigger, input, output, flows, errors,
  tables, effects on other contexts, and example, printed as an A4 PDF, each
  use case on two pages at most, listed by the index and checked by the test
  suite like `Members`; `demo_partner_id/0`, which serves no use case, is
  named as such, and the test accepts it.
- [x] **11.32** Publish the printable use cases of the `Identity` context,
  `identity_use_cases.md`, in the same way: fourteen use cases, one per use
  case module, `LinkMember` among them, which only other use cases call. The
  session's and the personal tokens' settings belong to the use cases whose
  modules serve them, and the rules of a user or a key that read a struct or
  a constant, such as the roles, are named as no use case. The context's
  diagram may take most of its printed page.
- [x] **11.33** Publish the printable use cases of the `Ledger` context,
  `ledger_use_cases.md`, in the same way: programs, wallets, movements,
  transactions, activity, overview, and reconciliation, seventeen use cases;
  keep the maximum amount on the facade as a documented setting that is not a
  use case, and the movements' helper modules as helpers whose port calls
  count for the use cases that use them.
- [x] **11.34** Publish the printable use cases of the `Webhooks` context,
  `webhooks_use_cases.md`, in the same way: the endpoint, the recording of
  movements and imports, the delivery, and the review of the events, five use
  cases; keep the demo receiver's functions on the endpoint's use case, whose
  module they delegate to, the delivery policy and the check of a delivery on
  the facade as documented functions that are not use cases, and the event's
  recording and the destination's resolution as helpers whose port calls
  count for the use cases that use them.
- [x] **11.35** Publish the printable use cases of the `Imports` context,
  `imports_use_cases.md`, in the same way: accepting a file, applying a row,
  a customer, and an operation, settling the rows, and reviewing imports, six
  use cases; keep the file's limits on the facade as documented functions
  that are not use cases, and name the port callbacks that only the
  pipeline's producer and supervisor call, reading the pending rows and
  waking the pipeline, on the same kind of item.
- [x] **11.36** Publish the printable use cases of the `Audit` context,
  `audit_use_cases.md`, in the same way: recording an action with the change
  it describes, for the use cases of the other contexts, and listing the
  entries for the operator, two use cases, with the table of the 20 actions
  the log records and their subjects.
- [x] **11.37** Publish the printable use cases of the `Health` context,
  `health_use_cases.md`, in the same way: checking readiness. With it, every
  context has its printable use cases, and the index no longer says that
  later steps add them.
- [x] **11.38** Keep the prints and the use cases in step with what they
  describe: `bin/use-cases-pdf` and `bin/data-model-pdf` record in a
  `prints.json` per folder the fingerprint of each print's sources, its
  document, the index with the reading guide, the style, the diagram, and the
  renderer's version, and `PrintsTest` fails when a source changed after its
  print or a document has no print, so a document that follows the code cannot
  leave its print behind; and the use cases' coherence test also checks that
  each error code a use case cites is in its modules' and facade's types or
  source, or the API's, and that each audit action it cites is an action of
  `Audit`, with every action its module records cited.
- [x] **11.39** Print the whole application as one poster of 16 A4 portrait
  pages, laid out 4 by 4 on a board, an A0 sheet in all: generate from the code,
  not by hand, a Graphviz diagram of every endpoint, OTP service, facade, use
  case, port, adapter, and external resource, tables, mailer, and HTTP
  receivers, in English, one band per context and one column per layer, and
  tile it through Chrome with each page's position, overlap, and crop marks,
  its smallest text at 7 pt or more (D75); the test suite fails when the
  committed graph is not the one the code gives, or the poster falls behind
  its graph, as the prints of step 11.38 do.
- [ ] **11.40** Test a redemption retried with the same idempotency key and
  another amount, as a partner retrying after a timeout does: in the store,
  under concurrency, and through the API, an exact retry returns the original
  redemption, the same key with another amount answers `idempotency_key_reused`
  and changes nothing, and a redemption refused for its balance records
  nothing, so its key runs again (D28); document the timeout case where the
  ledger's documents do not describe it yet.
- [x] **11.41** Update postgrex to 0.23.1 and plug to 1.21.0, past the
  advisories published after step 11.39: postgrex 0.23.0 was retired for its
  SCRAM authentication and had a high advisory, accepting a server that skips
  its signature when channel binding is required, so the audits of
  `mix quality` failed every pull request (D6); plug 1.21 names the `413`
  response *Content Too Large*, as RFC 9110 does, in both OpenAPI documents.

Acceptance: every improvement that the review accepted is delivered, and the
documentation describes the result.

### 12. Add real-time updates

- [ ] **12.1** Decide topics, event payloads, subscription access, and how a
  client recovers state after reconnecting.
- [ ] **12.2** Publish events only after successful database commits.
- [ ] **12.3** Expose the events through Phoenix Channels, testing subscription,
  payloads, and disconnect and reconnect behavior.

Acceptance: a subscribed client receives a confirmed movement, and a failed
operation publishes nothing.

### 13. Expire points

- [ ] **13.1** Decide the expiration rule, per earned lot or global, and its
  ledger entries.
- [ ] **13.2** Expire the points with a scheduled job and verify it.

Acceptance: expired points leave the balance through ledger entries, and the
ledger reconciles.

### 14. Exchange points between programs

- [ ] **14.1** Decide exchange rates, their source, and the entries of an
  exchange across two currencies.
- [ ] **14.2** Implement atomic, idempotent exchanges and their endpoint.
- [ ] **14.3** Record the settlement between programs and reconcile it,
  without real payments.

Acceptance: an exchange moves the points of both programs in one transaction,
each currency sums to zero, and the settlement reconciles.

### 15. Harden for production

- [ ] **15.1** Test the ledger's invariants with StreamData: generated
  sequences of earns, redemptions, and reversals, sequential and concurrent,
  keep every balance the sum of its entries and never negative, each
  transaction summing to zero, and a repeated idempotency key applying
  nothing twice.
- [ ] **15.2** Report errors to a tracking service, expose metrics from
  Telemetry, Oban's and Broadway's included, and run the reconciliation on a
  schedule that alerts on discrepancies.
- [ ] **15.3** Decide whether a machine stays running, weighing the first
  request's cold start against its cost, and apply the choice.
- [ ] **15.4** Restore a backup of the production database into a Neon branch,
  check it, and document the procedure.

Acceptance: generated sequences keep the ledger's invariants, errors and
discrepancies raise alerts, the cold start is decided, and a restore of the
production database has been proven.

### 16. Open the public demo

- [ ] **16.1** Decide rate limits and abuse prevention, and whether the demo
  data is reset periodically or isolated per visitor, together with the web
  client's public demo.
- [ ] **16.2** Implement them and verify them against the deployed API.

Acceptance: the demo can be public without visitors altering each other's
data or exhausting the API.

### 17. Absorb load with asynchronous batch earning

- [ ] **17.1** Decide asynchronous batch earning for campaigns, such as 50
  points to 100,000 members: the batch resource and its states, the `202`
  answer, how partners learn the outcome (status polling or the webhooks of
  section 8), the idempotency key of a batch and its items, and the queue,
  such as Oban. Redemptions stay synchronous, since they need the balance
  check at once.
- [ ] **17.2** Accept a batch, store it with its items, and answer `202`
  without applying any movement.
- [ ] **17.3** Apply the items with supervised workers in bounded database
  transactions, at a controlled rate, retrying failures without applying an
  item twice.
- [ ] **17.4** Store the balances of each program's system accounts,
  `issuance` and `redemption`, and keep them up to date with a durable job,
  outside the movement's transaction, so no movement waits on a row shared by
  the program: each transaction records its PostgreSQL transaction id, and
  each pass adds the entries of the transactions finished since the last one,
  below the oldest transaction still running, so it never skips one committed
  out of order; the summaries read the stored balance and when it was last
  updated, and the reconciliation checks it against the entries. Amend D27.
- [ ] **17.5** Expose the batch status and each item's outcome, and verify
  retries, duplicates, and a load test against the synchronous endpoints.

Acceptance: a large earn campaign is accepted at once, every item is applied
exactly once, the synchronous endpoints stay responsive while it runs, the
summaries read the system balances without summing every entry, and the
ledger reconciles.

## Acceptance checklist

This checklist covers Sprint 1. Later sprints use their section acceptance.

- [ ] `loyalty-engine-api` is its own Git repository.
- [ ] Phoenix is API-only.
- [ ] The repository has its own README and dependency management.
- [ ] PostgreSQL starts locally with Docker Compose.
- [ ] The API starts with environment-driven configuration, and no secrets or
  real credentials are committed.
- [ ] `GET /api/health` returns tested JSON with a success status and exposes no
  internal information.
- [ ] Liveness and readiness are documented if both are implemented.
- [ ] Quality commands are documented, minimal CI runs them, and `.gitignore`
  files exclude dependencies, build output, and secrets.
- [ ] The implementation and its trade-offs can be explained.

## Verification guidance

Use test-driven development for each meaningful behavior: see the test fail for
the intended reason, implement the smallest change, then refactor. Test business
rules in the domain, persistence and concurrency against PostgreSQL, and HTTP
contracts through the API. End-to-end tests of the main journeys, against the
deployed API, belong to the web client's section 13.

Every step that adds or changes an endpoint also adds or updates the requests
file of its use case in `apps/loyalty_engine_api/requests/`, with one request
per scenario and its assertions, following decision D39, and runs every file
with `mix requests` before the step is reviewed, following decision D41. It also
declares the endpoint's OpenAPI operation and schemas and regenerates
`openapi.json` with `mix openapi.export`, following decision D40.

Prefix new test names and roadmap commit subjects with the corresponding
`[BE_X_Y]` step identifier, following the project instructions in
[AGENTS.md](../AGENTS.md).

## Scope and limitations

The product expansion of sections 12 to 14 is refined once the ledger is
stable, checking current provider pricing and limits. The demo API already
accepts public writes: section 7 adds authentication, and section 16 rate
limiting and abuse prevention. Section 7 also decides the visibility of
member emails, which `GET /api/members` and `GET /api/members/:id` show to any
client until then.

Do not add Kubernetes, distributed clustering, an event-sourcing framework,
GenServers for ordinary CRUD, real payments, or blockchain features.
