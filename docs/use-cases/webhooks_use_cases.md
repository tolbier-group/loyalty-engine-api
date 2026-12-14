# Webhooks use cases

The use cases of the `Webhooks` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`webhooks_use_cases.pdf`](webhooks_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Webhooks` context notifies each partner of its movements and of the end
of its imports (D62, D68). Every partner has one endpoint, made at the demo
receiver when it is registered (step 8.7): a URL, whether it is enabled, and
the secret that signs its deliveries. Each earn, redemption, reversal, and
completed import records an event in its own transaction, and an Oban job
delivers it, signed as Standard Webhooks define, retrying until it is
delivered or its attempts run out.

Its facade is `LoyaltyEngine.Webhooks`. It depends on `Audit`, to record its
changes, on `Members`, for the customer of a movement, and on the structs of
`Ledger` and `Imports`; those three call it only through bridges that
implement their ports: `Bridges.PartnerWebhooks`, `Bridges.MovementWebhooks`,
and `Bridges.ImportWebhooks` (D62). Setting the endpoint, rotating its secret,
and redelivering an event take their actor, a `LoyaltyEngine.Audit.Actor`, and
record the change in the audit log in the same transaction (D74).

The adapters implement its ports: `Webhooks.Adapters.Ecto.EndpointStore` and
`Webhooks.Adapters.Ecto.EventStore` store the endpoints, the events, and their
attempts, `Webhooks.Adapters.Req.WebhookClient` posts a delivery,
`Webhooks.Adapters.Inet.AddressResolver` resolves a host, and
`Webhooks.Adapters.Oban.DeliveryWorker` runs each delivery's job. The events
routes act for the partner of the request's scope, with an API key too; the
endpoint's routes admit only the partner's users and operators (D72).

```mermaid
flowchart TB
  User[Partner's user, operator]
  Partner[Partner]
  Partners[Partners]
  Ledger[Ledger]
  Imports[Imports]
  Oban[Oban]
  Receiver[Demo receiver]

  subgraph Webhooks[Webhooks]
    WHK1([WHK-1 Manage the endpoint])
    WHK2([WHK-2 Record a movement's event])
    WHK3([WHK-3 Record an import's event])
    WHK4([WHK-4 Deliver an event])
    WHK5([WHK-5 Review the events])
  end

  User --> WHK1
  Partners --> WHK1
  Receiver --> WHK1
  Ledger --> WHK2
  Imports --> WHK3
  Oban --> WHK4
  Partner --> WHK5
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| WHK-1 Manage the endpoint | Partner's user, operator; Partners | `GET /api/v1/webhook-endpoint`, `PUT /api/v1/webhook-endpoint`, the secret's rotation, registering a partner | `ManageEndpoint` |
| WHK-2 Record a movement's event | Ledger | An earn, a redemption, or a reversal | `RecordMovement` |
| WHK-3 Record an import's event | Imports | An import that ends | `RecordImport` |
| WHK-4 Deliver an event | Oban | The event's delivery job | `DeliverEvent` |
| WHK-5 Review the events | Partner | `GET /api/v1/webhook-events`, an event, its redelivery | `ReviewEvents` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Webhooks.UseCases.*`, a port within `Webhooks.Ports.*`, and an adapter within
`Webhooks.Adapters.*`. A blank cell repeats the one above. WHK-2 and WHK-3
record through `RecordEvent`, and WHK-1 and WHK-4 resolve a host through
`Destination`.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| WHK-1 | `ManageEndpoint.create/1` | `EndpointRegistrar` | `Ecto.EndpointStore.create_endpoint/3` |
| | `ManageEndpoint.fetch/1` | `EndpointRegistrar` | `Ecto.EndpointStore.fetch_endpoint/1` |
| | `ManageEndpoint.put/3` | `EndpointRegistrar` | `Ecto.EndpointStore.update_endpoint/2` |
| | | `AddressResolver` | `Inet.AddressResolver.resolve/1` |
| | `ManageEndpoint.rotate_secret/2` | `EndpointRegistrar` | `Ecto.EndpointStore.rotate_secret/2` |
| WHK-2 | `RecordMovement.call/2` | `EventRecorder` | `Ecto.EventStore.insert_event/1` |
| WHK-3 | `RecordImport.call/1` | `EventRecorder` | `Ecto.EventStore.insert_event/1` |
| WHK-4 | `DeliverEvent.call/2` | `DeliveryLog` | `Ecto.EventStore.fetch_delivery/1` |
| | | `DeliveryLog` | `Ecto.EventStore.record_attempt/3` |
| | | `WebhookSender` | `Req.WebhookClient.post/4` |
| | | `AddressResolver` | `Inet.AddressResolver.resolve/1` |
| WHK-5 | `ReviewEvents.list/2` | `EventHistory` | `Ecto.EventStore.list_events/2` |
| | `ReviewEvents.fetch/2` | `EventHistory` | `Ecto.EventStore.fetch_event/2` |
| | `ReviewEvents.redeliver/3` | `EventHistory` | `Ecto.EventStore.redeliver_event/2` |

Two functions of the facade and two modules serve no use case of their own:

- **Not a use case:** `Webhooks.delivery_policy/0`, the attempts, the wait
  after each failed one, the time limit of an answer, and the signature's
  tolerance, constants of `Webhooks.DeliveryPolicy` that the worker and the
  client apply and the settings and the API's guide publish (D71); and
  `Webhooks.verify_delivery/4`, the check a partner makes of a delivery, in
  `Webhooks.Signature`, which the demo receiver makes as a partner would.
- **Not a use case:** `Webhooks.UseCases.RecordEvent`, which records an event
  for an enabled endpoint, a helper of WHK-2 and WHK-3; and
  `Webhooks.Destination`, which resolves a URL's host to a public address, a
  helper of WHK-1 and WHK-4. They call `EventRecorder` and `AddressResolver`
  for them.

## WHK-1. Manage the endpoint

A partner reads and sets where its events go, and rotates the secret that
signs them; a new partner gets its endpoint at the demo receiver.

- **Actor:** a partner's user or an operator acting for it; Partners, when a
  partner is registered (PAR-2); and the demo receiver and WHK-2 and WHK-3,
  which read the endpoint.
- **Entry points:** `GET /api/v1/webhook-endpoint`,
  `PUT /api/v1/webhook-endpoint`, and
  `POST /api/v1/webhook-endpoint/secret-rotation`, in
  `LoyaltyEngineApi.WebhookEndpoint.Controller`; `Bridges.PartnerWebhooks`;
  `LoyaltyEngineApi.DemoReceiver`; and `Webhooks.UseCases.RecordEvent`.
- **Facade:** `Webhooks.create_endpoint/1`, `Webhooks.fetch_endpoint/1`,
  `Webhooks.put_endpoint/3`, `Webhooks.rotate_secret/2`, and, for the demo
  receiver, `Webhooks.demo_receiver_url/1`, `Webhooks.demo_receiver?/1`, and
  `Webhooks.demo_failure_rate/1`, which `LoyaltyEngineApi.WebhookEndpoint.JSON`
  renders.
- **Module:** `Webhooks.UseCases.ManageEndpoint`.
- **Ports:** `EndpointRegistrar`, in `Ecto.EndpointStore.fetch_endpoint/1`,
  `Ecto.EndpointStore.create_endpoint/3`,
  `Ecto.EndpointStore.update_endpoint/2`, and
  `Ecto.EndpointStore.rotate_secret/2`; `AddressResolver`, in
  `Inet.AddressResolver.resolve/1`, through `Destination`.
- **Trigger:** a partner points its events at its server, turns them off,
  tries the retries with the demo receiver, or rotates a leaked secret.
- **Input:** the partner's public id; to set it, `url`, an `https` URL of at
  most 2048 characters whose host is public, `enabled`, or `demoReceiver:
  true` with `demoFailureRate`, from 0 to 100; and the actor.
- **Output:** `{:ok, endpoint}`, a `Webhooks.Endpoint`. The API answers `200`
  with the `webhookEndpoints` resource: `url`, `enabled`, `demoReceiver`,
  `demoFailureRate`, and, only after a rotation, `secret`.
- **Preconditions:** the caller manages the partner: an API key answers `403`
  `api_key_not_allowed`, and a user of another partner `403`
  `partner_user_required`.

```mermaid
sequenceDiagram
  participant U as Partner's user
  participant A as API
  participant W as Webhooks
  participant DB as PostgreSQL

  U->>A: PUT /api/v1/webhook-endpoint
  A->>W: put_endpoint(partner_id, attrs, actor)
  W->>DB: begin
  W->>W: the demo receiver's URL, or check the host is public
  W->>DB: update the URL and enabled, insert the audit entry
  W->>DB: commit
  A-->>U: 200, the endpoint without its secret
```

**Main flow:**

1. Creating, at a partner's registration, stores the demo receiver's URL,
   enabled, with a new secret, in the registration's transaction.
2. Setting runs through `Audit.record_with/4`: it casts the partner's id,
   turns `demoReceiver: true` into the demo receiver's URL with `?fail=503&
   rate=` for a failure rate, checks that any other URL's host resolves only
   to public addresses, updates the URL and `enabled`, keeping the secret,
   and records `webhook_endpoint_set` with both.
3. Rotating stores a new secret and records `webhook_secret_rotated` with the
   URL; the answer shows the secret this once.

**Alternative flows and errors:**

- **Invalid values:** `required`, `too_long`, or `invalid_format`, `422` per
  attribute; a private or reserved host is an `invalid_format` `url`, and a
  rate out of range an `invalid_format` `demoFailureRate`.
- **A host that does not resolve yet** is accepted: each delivery checks it.
- **Unknown partner,** or an id that is not a UUID: `partner_not_found`,
  `404`.
- **A rejected change** records nothing.

**Postconditions:**

- The partner has one endpoint, with a secret; setting it never shows or
  changes the secret, and a rotation makes the previous one invalid at once.

**Example:**

```http
PUT /api/v1/webhook-endpoint
Content-Type: application/vnd.api+json

{"data": {"type": "webhookEndpoints", "attributes": {
  "url": "https://hooks.coffee.example/loyalty", "enabled": true}}}
```

**Tables and other contexts:**

- **Tables:** `webhooks.endpoints`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4` for the audit entries.
- **Note.** The demo receiver's route is public: it answers `404` to an
  unknown partner and `401` to a delivery that does not verify, so it tells
  whether a partner's id exists, which is a random UUID.

## WHK-2. Record a movement's event

A partner's earn, redemption, or reversal becomes an event, to deliver to its
endpoint.

- **Actor:** Ledger, inside the movement's transaction (LED-8, LED-9,
  LED-10).
- **Entry points:** `Bridges.MovementWebhooks`, which implements
  `Ledger.Ports.MovementNotifier`; the movements of an import record none.
- **Facade:** `Webhooks.record_movement/2`.
- **Module:** `Webhooks.UseCases.RecordMovement`.
- **Ports:** `EventRecorder`, in `Ecto.EventStore.insert_event/1`, through
  `RecordEvent`.
- **Trigger:** a movement of the partner's program.
- **Input:** the partner's public id and the `Ledger.Transaction`, with its
  entries, accounts, wallets, and the program loaded.
- **Output:** `:ok`.
- **Preconditions:** the caller's database transaction is open, so the event
  commits or rolls back with the movement.

```mermaid
sequenceDiagram
  participant L as Ledger
  participant W as Webhooks
  participant M as Members
  participant DB as PostgreSQL

  L->>W: record_movement(partner_id, transaction)
  W->>DB: select the endpoint
  alt enabled
    W->>M: list_members_by_ids(partner_id, [member_id])
    W->>DB: insert the event, or nothing on its transaction
    W->>DB: insert its delivery job
  end
  W-->>L: :ok
```

**Main flow:**

1. `RecordEvent` reads the partner's endpoint through WHK-1.
2. For an enabled one, it builds the event: a new `evt_…` id, the type
   `transaction.earned`, `transaction.redeemed`, or `transaction.reversed`,
   and the payload, with the member's id and the customer reference the
   partner enrolled them under.
3. The store inserts the event and its Oban job in one transaction, which
   joins the movement's, so the jobs table is the outbox.

**Alternative flows and errors:**

- **A disabled endpoint** records nothing.
- **A movement already notified,** such as a retried request's, keeps its
  event: the unique transaction inserts nothing and enqueues nothing.
- **No endpoint** raises, rolling the movement back rather than losing its
  event; every partner has one from its registration.

**Postconditions:**

- The movement has at most one event, `pending`, with one job, both
  committed with the movement.

**Example:** the payload of an earn:

```json
{"id": "evt_6f1c…", "type": "transaction.earned",
 "timestamp": "2026-12-14T10:00:00Z",
 "data": {"id": "c41d…", "kind": "earn", "reason": "Purchase",
   "externalReference": "ORDER-981", "insertedAt": "2026-12-14T10:00:00Z",
   "reverses": null, "member": {"id": "8b0e…", "customerReference": "CUST-0042"},
   "entries": [{"account": "a1…", "currency": "COFFEE", "amount": -150},
     {"account": "b2…", "currency": "COFFEE", "amount": 150}]}}
```

**Tables and other contexts:**

- **Tables:** `webhooks.endpoints`, `webhooks.events`, `oban.oban_jobs`.
- **Other contexts:** `Members.list_members_by_ids/2`, for the customer
  reference (MEM-4).
- **Note.** A movement on a wallet whose member the partner did not enrol
  has a `null` member.

## WHK-3. Record an import's event

A partner's import that ends becomes an event, with its totals.

- **Actor:** Imports, inside the transaction that settles the import's last
  rows.
- **Entry points:** `Bridges.ImportWebhooks`, which implements
  `Imports.Ports.CompletionNotifier`, called by
  `Imports.UseCases.SettleRows`.
- **Facade:** `Webhooks.record_import/1`.
- **Module:** `Webhooks.UseCases.RecordImport`.
- **Ports:** `EventRecorder`, in `Ecto.EventStore.insert_event/1`, through
  `RecordEvent`.
- **Trigger:** the last row of an import is applied or fails.
- **Input:** the `Imports.Import`, completed, with its totals.
- **Output:** `:ok`.
- **Preconditions:** the caller's database transaction is open.

```mermaid
sequenceDiagram
  participant I as Imports
  participant W as Webhooks
  participant DB as PostgreSQL

  I->>W: record_import(import)
  W->>DB: select the endpoint
  alt enabled
    W->>DB: insert the event, or nothing on its import
    W->>DB: insert its delivery job
  end
  W-->>I: :ok
```

**Main flow:**

1. `RecordEvent` reads the import's partner's endpoint through WHK-1.
2. For an enabled one, it builds the `import.completed` event, whose
   payload has the import's id, `totalRows`, `appliedRows`, `failedRows`,
   and `insertedAt`, at the time of its last update.
3. The store inserts the event and its Oban job, as in WHK-2.

**Alternative flows and errors:**

- **A disabled endpoint** records nothing; **an import already notified**
  keeps its event; **no endpoint** raises, as in WHK-2.

**Postconditions:**

- The import has at most one event, `pending`, with one job.

**Example:** the payload:

```json
{"id": "evt_0a9e…", "type": "import.completed",
 "timestamp": "2026-12-14T10:05:00Z",
 "data": {"id": "5e7d…", "totalRows": 120, "appliedRows": 118,
   "failedRows": 2, "insertedAt": "2026-12-14T10:04:10Z"}}
```

**Tables and other contexts:**

- **Tables:** `webhooks.endpoints`, `webhooks.events`, `oban.oban_jobs`.
- **Other contexts:** none.

## WHK-4. Deliver an event

One attempt posts an event, signed, to the partner's endpoint; a failed one
is retried until the attempts run out.

- **Actor:** Oban, through the job each event enqueues, in the `webhooks`
  queue.
- **Entry points:** `Webhooks.Adapters.Oban.DeliveryWorker`, which retries
  as `Webhooks.DeliveryPolicy` says.
- **Facade:** none; only the worker runs it.
- **Module:** `Webhooks.UseCases.DeliverEvent`.
- **Ports:** `DeliveryLog`, in `Ecto.EventStore.fetch_delivery/1` and
  `Ecto.EventStore.record_attempt/3`; `WebhookSender`, in
  `Req.WebhookClient.post/4`; `AddressResolver`, in
  `Inet.AddressResolver.resolve/1`, through `Destination`.
- **Trigger:** the job's turn: right after the event's commit, then 5 s,
  5 min, 30 min, 2 h, 5 h, 10 h, and 10 h after each failed attempt, 8 in
  all over about 28 hours.
- **Input:** the event's id and whether this attempt is the last.
- **Output:** `:ok`, or an error that makes Oban retry.
- **Preconditions:** the event and the partner's endpoint exist.

```mermaid
sequenceDiagram
  participant O as Oban
  participant W as Webhooks
  participant DB as PostgreSQL
  participant P as Partner's server

  O->>W: call(event_id, last?)
  W->>DB: select the event and its endpoint
  W->>W: sign, resolve the host to a public address
  W->>P: POST the payload, with the webhook headers
  P-->>W: the status, or no answer in 10 s
  W->>DB: lock the event, insert the attempt, set its status
  W-->>O: :ok, or an error to retry
```

**Main flow:**

1. The store reads the event with its partner's endpoint; a delivered event
   ends there.
2. `Webhooks.Signature` signs the stored payload with the endpoint's secret:
   `webhook-id`, the event's id, `webhook-timestamp`, now, and
   `webhook-signature`, `v1,` and the HMAC-SHA256 of `id.timestamp.body`.
3. `Destination` resolves the URL's host; the client connects to that
   address, following no redirect and keeping only the answer's status.
4. The store locks the event, numbers the attempt after the last one, and
   stores it with its URL, status or error, and duration; the event becomes
   `delivered` on a `2xx`, `failed` after the last attempt, and stays
   `pending` otherwise.

**Alternative flows and errors:**

- **Not delivered:** another status, a timeout, or no connection is
  `{:status, status}` or `{:no_response, reason}`, and Oban retries.
- **A host that is not public,** or does not resolve, fails the attempt
  without connecting.
- **Unknown event:** the job is cancelled.
- **Two jobs of one event** number their attempts in turn, and a delivered
  event stays delivered whichever ends first.

**Postconditions:**

- Each attempt is kept, numbered, with the URL it went to; the event's status
  only moves from `pending`, and `delivered` is final.

**Tables and other contexts:**

- **Tables:** `webhooks.events`, `webhooks.endpoints`, `webhooks.attempts`,
  `oban.oban_jobs`.
- **Other contexts:** none.
- **Review.** `fetch_delivery/1` reads the endpoint without its `enabled`:
  disabling it stops new events but not the retries of those already
  recorded, which keep going to its current URL.
- **Note.** A delivery goes to the endpoint's URL at the time of the
  attempt, not the one the event was recorded for.

## WHK-5. Review the events

A partner sees its events and their attempts, to find why a delivery failed,
and redelivers a failed one.

- **Actor:** a partner, through its systems with an API key, or its users.
- **Entry points:** `GET /api/v1/webhook-events`,
  `GET /api/v1/webhook-events/:id`, and
  `POST /api/v1/webhook-events/:id/redelivery`, in
  `LoyaltyEngineApi.WebhookEvents.Controller`.
- **Facade:** `Webhooks.list_events/2`, `Webhooks.fetch_event/2`, and
  `Webhooks.redeliver_event/3`.
- **Module:** `Webhooks.UseCases.ReviewEvents`.
- **Ports:** `EventHistory`, in `Ecto.EventStore.list_events/2`,
  `Ecto.EventStore.fetch_event/2`, and `Ecto.EventStore.redeliver_event/2`.
- **Trigger:** a delivery failed, or the partner checks what it was sent.
- **Input:** the partner's public id; a page, as in MEM-3; an event's public
  id, `evt_…`; and, to redeliver, the actor.
- **Output:** a page of `Webhooks.Event`, newest first, `200`; one event with
  its payload and its attempts in order, `200`; or the event, `pending`
  again, `202`. Each `webhookEvents` resource has `eventType`, `status`,
  `transactionId` or `importId`, and its times.
- **Preconditions:** the event is the partner's.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant W as Webhooks
  participant DB as PostgreSQL

  C->>A: POST /api/v1/webhook-events/:id/redelivery
  A->>W: redeliver_event(partner_id, id, actor)
  W->>DB: begin, lock the partner's event
  W->>DB: set it pending, insert a new job
  W->>DB: insert the audit entry, commit
  A-->>C: 202, the event
```

**Main flow:**

1. Listing validates the page and reads the partner's events, newest first,
   with their total.
2. Fetching reads the event with its attempts, by number.
3. Redelivering runs through `Audit.record_with/4`: it locks the failed
   event, sets it `pending`, enqueues a new job for the same event and id,
   and records `webhook_event_redelivered` with the event's id, each time.

**Alternative flows and errors:**

- **Invalid page:** `400`. **Unknown event,** or another partner's: `404`.
- **An event that has not failed:** `not_failed`, `409`, recorded nothing.

**Postconditions:**

- A redelivered event is `pending` with a new job, whose attempts continue
  its numbering; the partner drops a repeated id, as Standard Webhooks ask.

**Example:** `GET /api/v1/webhook-events/:id` of a failed earn answers, with
its payload shortened:

```json
{"data": {"type": "webhookEvents", "id": "evt_6f1c…",
  "attributes": {"eventType": "transaction.earned", "status": "failed",
    "transactionId": "c41d…", "importId": null, "payload": {},
    "attempts": [{"number": 1, "url": "https://hooks.coffee.example/loyalty",
      "statusCode": 503, "error": null, "durationMs": 84}]}}}
```

**Tables and other contexts:**

- **Tables:** `webhooks.events`, `webhooks.attempts`, `oban.oban_jobs`, and
  `audit.entries`.
- **Other contexts:** `Audit.record_with/4` for the audit entry.
