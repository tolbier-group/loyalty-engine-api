# Imports walkthrough

This document follows a partner's file from its upload to the outcome of each
of its rows, step by step: which modules act, which rows of
[the data model](DATA_MODEL.md) change, and what happens when something fails.
[D68](DECISIONS.md#d68-import-a-partners-file-with-one-broadway-pipeline-over-postgresql)
has the reasons behind the design.

Uploading a file, applying its rows, and following it exist today, since steps
10.2 to 10.6 of [the roadmap](REQUIREMENTS.md), and step 10.7 verifies that it
recovers: [see it recover](#see-it-recover).

## The idea in one minute

A partner sends one file with thousands of customers and operations. The work
is split in two halves that do not wait for each other:

1. **The upload** checks the file, stores one row per line, and answers at
   once. Nothing is applied yet.
2. **The pipeline**, always running in the background, takes the stored rows
   little by little, applies each one, and writes down its outcome.

```mermaid
flowchart LR
  Partner -->|uploads a file| Upload[1. Upload]
  Upload -->|answers 202 at once| Partner
  Upload -->|one pending row per line| DB[(imports.rows)]
  DB -->|pending rows| Pipeline[2. Pipeline]
  Pipeline -->|applied or failed| DB
  Pipeline -->|enrols and renames customers| Members
  Pipeline -->|earns and redeems points| Ledger
```

The table between them is the queue. Because it is in PostgreSQL, a crash or
a deployment loses nothing: what is not done is still written there as
`pending`.

## The pieces

| Piece | Module | In one sentence |
| --- | --- | --- |
| Controller | `LoyaltyEngineApi.Imports.Controller` | Reads the request, whose body is the file in an upload, and answers |
| Facade | `LoyaltyEngine.Imports` | The only entrance to the context |
| Upload | `UseCases.AcceptFile` | Stores the rows of a file as an import |
| File | `ImportFile`, `ImportRecord` | Know the lines of a file, and the fields of a line |
| Pipeline | `Pipeline` | Configures Broadway: how many processes, and what each does |
| Supervision | `PipelineSupervisor`, `Pipeline.Watchdog` | Start the whole pipeline again when any of its processes dies |
| Producer | `Pipeline.Producer` | Reads pending rows when the processors ask for them |
| Row | `UseCases.ApplyRow` | Applies any row, trying again after an unexpected error |
| Customer | `UseCases.ApplyCustomer` | Enrols or renames a customer through `Members` |
| Operation | `UseCases.ApplyOperation` | Earns or redeems points through `Ledger` |
| Reader | `UseCases.ReviewImports` | Lists the imports, their progress, and their rows |
| Ports | `ImportRecorder`, `RowQueue`, `ImportHistory` | What the context needs from a database |
| Store | `Adapters.Ecto.ImportStore` | Implements the three ports over PostgreSQL |

All but the controller are in `apps/loyalty_engine/lib/loyalty_engine/imports/`.

```mermaid
flowchart TB
  subgraph API[loyalty_engine_api]
    Controller[Imports.Controller]
  end
  subgraph Imports[Imports context]
    Facade[Imports facade] --> AcceptFile
    Facade --> ReviewImports
    ReviewImports --> History([ImportHistory port])
    Store -. implements .-> History
    Facade --> ImportFile --> ImportRecord
    AcceptFile --> Recorder([ImportRecorder port])
    Pipeline --> Producer
    Producer --> Queue([RowQueue port])
    Pipeline -->|settles outcomes| SettleRows
    SettleRows --> Queue
    SettleRows --> Notifier([CompletionNotifier port])
    Pipeline --> ApplyRow
    ApplyRow --> ApplyCustomer
    ApplyRow --> ApplyOperation
    Store[ImportStore] -. implements .-> Recorder
    Store -. implements .-> Queue
  end
  Controller --> Facade
  ApplyCustomer --> Members[Members facade]
  ApplyOperation --> Members
  ApplyOperation --> Ledger[Ledger facade]
  Bridge[Bridges.ImportWebhooks] -. implements .-> Notifier
  Bridge --> Webhooks[Webhooks facade]
  Store --> DB[(PostgreSQL)]
```

`Imports` enrols no one and moves no points by itself: it asks the `Members`
and `Ledger` facades, so a row follows the same rules as a request to the API.

## The data model

An upload writes `imports.imports` and `imports.rows`. Applying a customer
writes the same tables as any enrolment: `members`, `wallets`, and
`enrolments`. Applying an operation writes those of any movement, which
[the ledger walkthrough](LEDGER_WALKTHROUGH.md) explains.

```mermaid
erDiagram
  PARTNERS ||--o{ IMPORTS : uploads
  IMPORTS ||--|{ IMPORT_ROWS : "has one per line"
  TRANSACTIONS |o--o{ IMPORT_ROWS : "is what an operation did"
  PARTNERS ||--o{ ENROLMENTS : "has customers"
  MEMBERS ||--|{ ENROLMENTS : "is a customer by"
  MEMBERS ||--|| WALLETS : "owns, by public_id"
  USERS |o--o{ IMPORTS : "acted by"
  API_KEYS |o--o{ IMPORTS : "acted by"
  IMPORTS {
    uuid public_id UK
    uuid partner_id FK
    text status "processing, completed"
    int total_rows
    uuid acted_by_user_id FK "one of the two"
    uuid acted_by_api_key_id FK "one of the two"
  }
  IMPORT_ROWS {
    bigint import_id FK
    int line "unique in its import"
    text record "customer, operation"
    text customer_reference
    jsonb data "the other fields"
    text status "pending, applied, failed"
    text reason "only when failed"
    uuid transaction_id FK "only of an applied operation"
  }
  ENROLMENTS {
    uuid partner_id FK
    bigint member_id FK
    text customer_reference "unique per partner"
    text name
  }
```

No foreign key joins a row to the customer it enrolled. They match by the
partner and the `customer_reference`. Several rows may have one transaction, when
a file is uploaded again.

### The states of a row

```mermaid
stateDiagram-v2
  [*] --> pending: the file is accepted
  pending --> applied: its change was made
  pending --> failed: its change is not possible
  applied --> [*]
  failed --> [*]
```

A row settles once. An outcome is stored only over `pending`, so a later one
never replaces it. Being inside the pipeline is not a state: to the database
such a row is still `pending`, which is what makes it safe to lose the
pipeline at any moment.

### The states of an import

```mermaid
stateDiagram-v2
  [*] --> processing: the file is accepted
  processing --> completed: no row is pending
  completed --> [*]
```

It is completed even when some of its rows failed, together with the outcome
of its last row.

## The example

The partner Acme uploads this file. It already has the customer `C-2`, Bob,
with the email `bob@example.com`.

```json
{"record":"customer","customerReference":"C-1","name":"Ada","email":"ada@example.com"}
{"record":"customer","customerReference":"C-2","name":"Robert","email":"bob@example.com"}
{"record":"customer","customerReference":"C-3","name":"Eve","email":"not an email"}
{"record":"operation","customerReference":"C-1","operationId":"op-1","type":"earn","currency":"ACME","amount":100}
{"record":"operation","customerReference":"C-1","operationId":"op-2","type":"redeem","currency":"ACME","amount":30}
{"record":"operation","customerReference":"C-3","operationId":"op-3","type":"earn","currency":"ACME","amount":50}
```

The tables below show only the columns that matter.

## Step 1. Upload the file

`POST /api/v1/imports` takes the file as its body, with the content type
`application/jsonl`. The partner's systems send it with an API key, and its
users, or an operator acting for the partner, with their own credentials.

```mermaid
sequenceDiagram
  autonumber
  actor P as Partner
  participant C as Imports.Controller
  participant A as AcceptFile
  participant T as Audit
  participant F as ImportFile
  participant S as ImportStore
  participant DB as PostgreSQL
  P->>C: POST /api/v1/imports, with the file
  C->>C: read the body, up to 10 MB
  C->>F: read_file(content)
  F-->>C: 6 rows
  C->>A: accept_file(partner, rows, actor)
  A->>T: record_with(import_created, accept the file)
  T->>DB: BEGIN
  T->>A: accept the file
  A->>S: insert_import(import, rows)
  S->>DB: INSERT 1 import, processing
  S->>DB: INSERT 6 rows, pending, up to 5,000 at a time
  S-->>A: import
  A-->>T: import
  T->>DB: INSERT the audit entry
  T->>DB: COMMIT
  T-->>A: import
  A-->>C: import
  C-->>P: 202 Accepted, processing, 6 rows
```

The import, its rows, and the audit entry share one transaction: all of them
are stored, or none.

`imports`

| id | partner_id | status | total_rows |
| --- | --- | --- | --- |
| 1 | Acme | processing | 6 |

`imports.rows`

| id | import_id | line | record | customer_reference | status | reason |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 1 | 1 | customer | C-1 | pending | — |
| 2 | 1 | 2 | customer | C-2 | pending | — |
| 3 | 1 | 3 | customer | C-3 | pending | — |
| 4 | 1 | 4 | operation | C-1 | pending | — |
| 5 | 1 | 5 | operation | C-1 | pending | — |
| 6 | 1 | 6 | operation | C-3 | pending | — |

Line 3 has a bad email, and the file is accepted even so: the upload checks
only the file's shape. Whether a value is acceptable is decided when its row
is applied, so one bad customer does not reject a file of thousands.

### When the file is rejected

A file whose shape is wrong is rejected whole. Say that line 3 were cut short:

```mermaid
sequenceDiagram
  autonumber
  actor P as Partner
  participant C as Imports.Controller
  participant F as ImportFile
  P->>C: POST /api/v1/imports, with the file
  C->>F: read_file(content)
  F-->>C: line 3 is not JSON
  C-->>P: 422 invalid_json, line 3
```

`ImportFile` reads a line at a time, up to the first that is not valid, without
decoding one of over 10,000 bytes, so no line takes much memory. The database
does not take part. A rejected file leaves no trace: no import, no rows, and no
audit entry. The partner fixes the file and uploads it again. [The
architecture](ARCHITECTURE.md#imports) has the list of the codes.

## Step 2. The pipeline takes the rows

The pipeline starts with the application and serves every import. It does not
know when a file arrives: it looks for pending rows.

### What GenStage does: ask before sending

If a process sends work faster than another one does it, the work piles up in
memory. GenStage turns that around: the **consumer asks** for an amount, its
demand, and the **producer sends** no more than that.

Here the processors ask and `Pipeline.Producer` sends. With 50,000 rows
pending, only the few that are about to be applied are in memory. The rest
wait in PostgreSQL.

When there are fewer rows than demanded, the producer sends what there is,
remembers how many it owes, and looks again a second later.

### What Broadway does: the rest of the chain

Broadway builds on GenStage. The project gives it a configuration and two
functions, and it creates and supervises the processes:

```mermaid
flowchart LR
  DB[(imports.rows)] -->|list_pending| Producer
  Producer -->|C-1| P1[processor 1]
  Producer -->|C-2| P2[processor 2]
  Producer -->|C-3| P3[processor 3]
  Producer --> P4[processor 4]
  P1 & P2 & P3 & P4 -->|row and outcome| Batcher
  Batcher -->|up to 100, or 500 ms| BP[batch processor]
  BP -->|settle| DB
  BP -. acknowledge .-> Producer
```

- **Four processors** apply rows at the same time, one row each. Four is well
  below the 10 database connections, which the API's requests need too.
- **Partitions** keep the order. A hash of the partner and the customer
  reference chooses the processor, so all the rows of `C-1` go to the same one
  and are applied in the order of the file. Different customers advance at the
  same time.
- **The batcher** gathers outcomes, so that 100 rows cost one transaction to
  settle instead of 100.
- **The acknowledgement** tells the producer that a row has left the pipeline.
  Until then the row is *in flight*: still `pending` in the database, so the
  producer keeps its id to not send it twice.

### A row from end to end

```mermaid
sequenceDiagram
  autonumber
  participant DB as PostgreSQL
  participant Q as Producer
  participant P as Processor
  participant R as ApplyRow
  participant B as Batcher
  P->>Q: demand, 10 rows
  Q->>DB: pending rows, not in flight
  DB-->>Q: rows 1, 2, and 3
  Note over Q: rows 1, 2, 3 in flight, 7 still owed
  Q->>P: row 1, and 2 and 3 to others
  P->>R: call(row 1)
  R-->>P: applied
  P->>B: row 1, applied
  Note over B: waits for 100 rows or 500 ms
  B->>DB: settle the outcomes, in one transaction
  B-->>Q: acknowledge rows 1, 2, and 3
  Note over Q: none in flight
  Q->>DB: on the acknowledgement, pending rows, not in flight
  DB-->>Q: rows 4, 5, and 6
```

Rows 4 to 6 are operations, which wait while a customer of their file is
pending. Once the first three rows settle, the read after their
acknowledgement finds them. Until then the database does not offer them: the
producer needs no memory of which phase each file is in. Since step 11.7 a new
file wakes the producer too: the transaction that stores its rows notifies
`import_rows_pending`, and the producer reads as soon as it commits. With
nothing to read, it looks again only every 30 seconds.

## Step 3. Apply a customer

`ApplyCustomer` looks for the customer reference among the partner's customers.
What it finds decides the rest:

```mermaid
flowchart TB
  Start[Row of a customer] --> Known{Does the partner have<br/>that reference?}
  Known -->|no| Enrol[Members.enrol, without a notice]
  Enrol -->|valid| Applied([applied])
  Enrol -->|a field is not valid| Invalid([failed: name_required,<br/>email_invalid_format…])
  Enrol -->|another reference has the email| Taken([failed: already_enrolled])
  Known -->|yes| Email{Does the row have<br/>another email?}
  Email -->|yes| Mismatch([failed: email_mismatch])
  Email -->|no| Name{Does it have a name?}
  Name -->|no| Applied
  Name -->|yes| Rename[Members.rename]
  Rename -->|valid| Applied
  Rename -->|too long| Long([failed: name_too_long])
```

A blank name or email counts as missing, and emails are compared without
regard to case.

### Ada, an unknown customer

```mermaid
sequenceDiagram
  autonumber
  participant R as ApplyCustomer
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL
  R->>M: fetch_member_by_reference(Acme, C-1)
  M->>DB: SELECT the enrolment
  M-->>R: not found
  R->>M: enrol(Acme, Ada's data, notify: false)
  M->>DB: BEGIN
  M->>DB: INSERT the member, unless the email has one
  alt the member is new
    M->>L: open_wallet(member)
    L->>DB: INSERT the wallet
  end
  M->>DB: INSERT the enrolment
  M->>DB: COMMIT
  M-->>R: enrolled
  Note over R: applied
```

Members are global: if another partner already enrolled `ada@example.com`, the
enrolment joins that member and their wallet instead of creating them. No
email is sent, unlike an enrolment through the API, since a file could send
thousands.

### Bob, a known customer

```mermaid
sequenceDiagram
  autonumber
  participant R as ApplyCustomer
  participant M as Members
  participant DB as PostgreSQL
  R->>M: fetch_member_by_reference(Acme, C-2)
  M->>DB: SELECT the enrolment
  M-->>R: Bob, bob@example.com
  R->>R: is the email the same?
  alt the same, or none in the row
    R->>M: rename(enrolment, Robert)
    M->>DB: UPDATE the enrolment's name
    M-->>R: renamed
    Note over R: applied
  else another one
    Note over R: failed, email_mismatch
  end
```

Only the name changes. Another email would be another member, with another
wallet, and would leave the customer's points behind.

### After the customers

Eve is unknown and her email is not valid, so her row fails, and the others do
not notice.

`imports.rows`

| id | line | record | customer_reference | status | reason |
| --- | --- | --- | --- | --- | --- |
| 1 | 1 | customer | C-1 | applied | — |
| 2 | 2 | customer | C-2 | applied | — |
| 3 | 3 | customer | C-3 | failed | email_invalid_format |
| 4 to 6 | 4 to 6 | operation | C-1, C-1, C-3 | pending | — |

`enrolments` of Acme

| customer_reference | name | email |
| --- | --- | --- |
| C-2 | Robert | `bob@example.com` |
| C-1 | Ada | `ada@example.com` |

## Step 4. Apply an operation

With the customers settled, the producer takes the operations. Rows 4 and 5
are Ada's, so one processor applies both, and the earn comes before the
redemption that spends it.

```mermaid
sequenceDiagram
  autonumber
  participant R as ApplyOperation
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL
  R->>M: fetch_member_by_reference(Acme, C-1)
  alt the partner has no such customer
    M-->>R: not found
    Note over R: failed, unknown_customer
  else it has
    M-->>R: Ada
    R->>L: fetch_wallet_id(Ada)
    L-->>R: the id of Ada's wallet
    R->>L: earn_points(Acme, 100 ACME, actor, notify: false)
    L->>DB: BEGIN
    L->>DB: INSERT the transaction, unless its key has one
    alt the key is new
      L->>DB: INSERT its entries and UPDATE the balance
      L->>DB: SELECT the transaction's entries and the member's email
      L->>DB: INSERT the audit entry, points_earned
      L->>DB: COMMIT
      L-->>R: the new transaction
      Note over R: applied, with the transaction
    else the key has the same operation
      L->>DB: INSERT the audit entry, which is already there
      L->>DB: COMMIT, with nothing changed
      L-->>R: the first transaction
      Note over R: applied, with the first transaction
    else the key has another operation
      L->>DB: ROLLBACK
      L-->>R: idempotency_key_reused
      Note over R: failed, idempotency_key_reused
    end
  end
```

Three things differ from a movement made through the API:

- **The idempotency key** is `import:<partner>:<operationId>`, such as
  `import:Acme:op-1`, so the partner's own id identifies an operation in every
  file it uploads.
- **The actor** is whoever uploaded the file. Since step 11.28 the ledger
  records each operation in the audit log as them, as it records any other
  movement, which takes a new operation up to 18 queries.
- **No webhook** is sent: a file could cause thousands. The import sends one
  when it ends.

A redemption of more points than the customer has fails with
`insufficient_balance`, as it does through the API.

### After the operations

Eve was not enrolled, so there is no customer to give her points to.

`imports.rows`

| id | line | record | customer_reference | status | reason | transaction_id |
| --- | --- | --- | --- | --- | --- | --- |
| 4 | 4 | operation | C-1 | applied | — | t1 |
| 5 | 5 | operation | C-1 | applied | — | t2 |
| 6 | 6 | operation | C-3 | failed | unknown_customer | — |

`transactions`

| public_id | type | idempotency_key |
| --- | --- | --- |
| t1 | earn | `import:Acme:op-1` |
| t2 | redeem | `import:Acme:op-2` |

Ada's balance is 70 ACME. No row is pending, so the import is complete.

`imports`

| id | partner_id | status | total_rows |
| --- | --- | --- | --- |
| 1 | Acme | completed | 6 |

## Step 5. Complete the import

Storing the outcomes of the last rows also completes their import and records
its webhook event, in the same transaction:

```mermaid
sequenceDiagram
  autonumber
  participant B as Batcher
  participant U as SettleRows
  participant S as ImportStore
  participant W as Bridges.ImportWebhooks, Webhooks facade
  participant DB as PostgreSQL
  B->>U: the outcomes
  U->>DB: BEGIN
  U->>S: settle(outcomes)
  S->>DB: UPDATE the rows that are pending
  S->>DB: UPDATE their imports, adding the rows applied and failed
  S->>DB: UPDATE those without pending rows, completed
  S-->>U: the imports completed
  loop each import completed
    U->>W: notify(import)
    W->>DB: INSERT the import.completed event and its delivery job
  end
  U->>DB: COMMIT
  U-->>B: ok
```

Two processes may settle the last rows of an import at the same time. The
first to add its rows locks the import until it commits, so the second finds
them already counted, and completes it. Only rows that were pending count, so
settling one twice counts it once.

Only one transaction takes an import from `processing` to `completed`, so it
has one event, whose totals tell the partner that it ended:

```json
{
  "id": "evt_5f0e3a52-0f0b-4c39-9d8c-0a4f5d1f7c11",
  "type": "import.completed",
  "timestamp": "2026-12-10T10:00:02.481920Z",
  "data": {
    "id": "9b2f7c1e-6f0d-4f6e-8a55-2d1c3b4a5e6f",
    "totalRows": 6,
    "appliedRows": 4,
    "failedRows": 2,
    "insertedAt": "2026-12-10T10:00:00.120334Z"
  }
}
```

Oban delivers it, signed, like any other event, and an endpoint that is disabled
records none. Were recording it to fail, nothing of the transaction would be
stored: the last rows would stay pending and be tried again, without effect on
the points.

## Step 6. Follow the import

The answer to the upload has the import's id, with which the partner asks how
it goes, and what each row did:

```mermaid
sequenceDiagram
  autonumber
  actor P as Partner
  participant C as Imports.Controller
  participant R as ReviewImports
  participant S as ImportStore
  participant DB as PostgreSQL
  loop until it is completed
    P->>C: GET /api/v1/imports/1
    C->>R: fetch(Acme, 1)
    R->>S: fetch_import(Acme, 1)
    S->>DB: the import, if it is Acme's
    S-->>R: the import and its progress
    R-->>C: the import
    C-->>P: 200, processing, 2 applied, 1 failed, 3 pending
  end
  P->>C: GET /api/v1/imports/1/rows?filter[status]=failed
  C->>R: list_rows(Acme, 1, failed, page 1)
  R->>S: fetch_import(Acme, 1)
  R->>S: list_rows(import, failed, page 1)
  S->>DB: the failed rows, by line
  S-->>R: rows 3 and 6
  R-->>C: the page
  C-->>P: 200, with the reason of each
```

Since step 10.12 the import keeps how many of its rows are applied and how many
failed, so asking for its progress reads none of them, however often the
partner asks. `GET /api/v1/imports` lists all the imports of the partner, newest
first.

## The same file again

A partner that is not sure whether its file arrived can upload it again. It is
a new import, with its own rows, and it changes nothing:

```mermaid
sequenceDiagram
  autonumber
  actor P as Partner
  participant I as Imports
  participant M as Members
  participant L as Ledger
  P->>I: the same file
  I-->>P: 202 Accepted, a new import
  I->>M: Ada, C-1
  M-->>I: known, with the same email and name
  Note over I: applied, nothing changed
  I->>L: earn 100 ACME, key import:Acme:op-1
  L-->>I: t1, which already exists
  Note over I: applied, with t1
```

This is also how to fix rows that failed: correct them in the file, and upload
all of it. Those already applied stay as they are. An operation that was
applied keeps its `operationId` for ever, and using it for another one fails
with `idempotency_key_reused`.

## When something fails

Two properties make every case below simple:

- **Applying an applied row again has no effect.** The customer is known, with
  the same email and name, and the operation's key has its transaction. So when
  in doubt, the pipeline does the row again.
- **A failed row is not applied again once a later row of its customer has
  run.** It leaves nothing that a second try would find, and by then it could
  go well: a redemption rejected for its balance would find the points of a
  later earn. So its outcome is stored before the next row runs, since step
  10.9.

The examples use a customer, and an operation behaves alike.

### A row has an unexpected error

Such as a bug. The processor tries three times, waiting 100 and then 200 ms, and
the later rows of that customer wait with it. An unavailable database is not
one of these: [the row waits for it](#the-database-is-unavailable).

```mermaid
sequenceDiagram
  autonumber
  participant P as Processor
  participant R as ApplyRow
  participant C as ApplyCustomer
  P->>R: call(row)
  R->>C: attempt 1
  C--xR: unexpected error, logged
  Note over R: waits 100 ms
  R->>C: attempt 2
  C--xR: unexpected error, logged
  Note over R: waits 200 ms
  R->>C: attempt 3
  alt it works
    C-->>R: applied
    R-->>P: applied
  else it fails again
    C--xR: unexpected error, logged
    R-->>P: failed, internal_error
  end
```

A row that fails for a reason of its own, such as `email_mismatch`, is not
tried again: it would fail the same way.

### The outcomes cannot be stored

The customer is enrolled, but storing the outcome raises an error, such as that
of a notification that cannot be recorded.

```mermaid
sequenceDiagram
  autonumber
  participant DB as PostgreSQL
  participant Q as Producer
  participant P as Processor
  participant B as Batcher
  Q->>P: row 1
  P->>DB: enrol Ada
  P->>B: row 1, applied
  B--xDB: settle, which fails
  B-->>Q: acknowledge row 1, failed
  Note over Q,DB: row 1 is no longer in flight, and is still pending
  Q->>DB: pending rows
  DB-->>Q: row 1
  Q->>P: row 1, again
  P->>DB: Ada is known, nothing changes
  P->>B: row 1, applied
  B->>DB: settle
  B-->>Q: acknowledge row 1
```

The producer forgets a row whether it went well or not. The database is the
one that knows what is left to do.

That is for a row that was applied. The outcome of a failed row is stored by its
processor, which tries until it goes well, so that no later row of the customer
runs before.

### The database is unavailable

`list_pending` answers `{:error, :unavailable}` instead of raising, and the
producer looks again a second later. Raising would restart the producer over
and over, until its supervisors gave up and took the application down.

The rows already in the pipeline wait too, since step 10.9. `ApplyRow` and
`SettleRows` try again for as long as the database has no connection to give,
or ends those it had, first after 50 ms and at most every 5 seconds. No row
fails for it, and the customer's later rows wait behind.

### A process crashes

```mermaid
flowchart TB
  App[LoyaltyEngine.Supervisor] --> Repo
  App --> PubSub[Phoenix.PubSub]
  App --> Oban
  App --> PipelineSup[Imports.PipelineSupervisor]
  PipelineSup --> Watchdog[Pipeline.Watchdog]
  PipelineSup --> Pipeline[Imports.Pipeline]
  Pipeline --> PS[producer supervisor] --> Producer
  Pipeline --> XS[processor supervisor] --> X1[processors 1 to 4]
  Pipeline --> BS[batchers supervisor] --> Batcher
  BS --> BP[batch processor]
  Pipeline --> Terminator[terminator, for the shutdown]
```

Since step 10.11 the whole pipeline stops and starts again, whichever of its
processes dies, and reads the rows still pending, in their order. `Watchdog`
monitors every stage and stops when one dies, and `PipelineSupervisor` is *one
for all*: when one of its children stops, it stops the other, and starts both.

Broadway alone would start again only some of the processes, which is not
enough here:

- **A processor or the batcher.** The producer would go on taking the rows that
  died with it as in flight, so they would never end, nor would their import.
- **The producer.** The new one would not know which rows the processors have,
  and would send them again. A redemption rejected the first time could find the
  second time the points of a later earn.

### The application stops

A deployment, or the demo's machine, which stops when no request arrives. The
pipeline started last, so it stops first, with the database still there:

```mermaid
sequenceDiagram
  autonumber
  participant S as Supervisor
  participant Q as Producer
  participant P as Processors
  participant B as Batcher
  participant DB as PostgreSQL
  S->>Q: prepare for draining
  Note over Q: looks for no more rows
  Q-->>P: no more rows will come
  P->>B: the outcomes of the rows they have
  B->>DB: settle
  B-->>S: done
  S->>S: stop Oban, PubSub, and the Repo
  Note over DB: the other rows stay pending until the next start
```

If it is killed before it ends, the rows it had are pending too.

## Who guarantees what

| Guarantee | How |
| --- | --- |
| A file is stored whole or not at all | One transaction |
| No line is lost | Its row is `pending` until its outcome is stored |
| A line applied twice enrols one customer | The customer reference is unique per partner, and a known customer is only renamed |
| An operation applied twice moves points once | Its idempotency key is unique in the ledger |
| No operation goes before the customers of its file | It is not taken while one of them is pending |
| A row keeps its first outcome | It settles only when it is `pending` |
| A crash does not change a failure | It is stored before the customer's next row runs |
| An outage fails no row | Applying it and storing its outcome wait for the database |
| A customer's rows are applied in order | Partition by partner and customer reference |
| A bad row does not stop the others | Its outcome is `failed`, with a reason |
| A large file does not fill the memory | It is read a line at a time, and the producer sends only what is demanded |
| A partner touches only its own customers | The partner is the import's, never the file's |
| The data of customers stays out of the logs | The row's fields are redacted when it is printed |

Two limits to keep in mind:

- **One instance.** The order by customer holds in one running instance of the
  API, as the demo has. Two would need a lock first.
- **One queue.** Every import shares the pipeline, oldest row first, so a large
  file delays the next ones.

## See it recover

`RecoveryTest` checks it on every change. It imports a file of 5 customers and
50 operations, kills every process of the pipeline at once, and starts it again.
It does so at three moments, the delicate ones:

| The pipeline dies while | What PostgreSQL keeps | What happens next |
| --- | --- | --- |
| A movement is not committed | Neither the movement nor its outcome | The row is applied |
| A movement is committed, and not its row's outcome | The movement | The row is applied again, and its key answers the same transaction |
| The outcomes of a batch are not committed | The movements | The same, for each row of the batch |

Each time, every operation has exactly one transaction, the balances are right,
the ledger reconciles, and the partner gets one `import.completed` event. The
data is committed for real, since the tests' sandbox would hide what PostgreSQL
does with the transaction of a killed process.

Another test kills the pipeline after a redemption is rejected and before any
batch is stored, when the customer has already earned points that would pay for
it. The redemption stays rejected. Others kill each process of the pipeline
alone.

To show it in a demo, kill the server itself while it imports a large file. Do
it locally, where the API runs with `mix phx.server`: the import stays, with its
200 customers.

1. Set an API key of a partner and the currency of one of its programs, and
   write a file of 200 customers and 10,000 operations, with ids of its own each
   time:

   ```bash
   export KEY=le_live_...
   export CURRENCY=PRM
   awk -v run="$(date +%s)" -v currency="$CURRENCY" 'BEGIN {
     for (i = 0; i < 200; i++)
       printf "{\"record\":\"customer\",\"customerReference\":\"demo-%d\",\"name\":\"Demo %d\",\"email\":\"demo-%d@example.com\"}\n", i, i, i
     for (n = 0; n < 10000; n++)
       printf "{\"record\":\"operation\",\"customerReference\":\"demo-%d\",\"operationId\":\"demo-%d-%d\",\"type\":\"%s\",\"currency\":\"%s\",\"amount\":10}\n", n % 200, run, n, (int(n / 200) % 2 ? "redeem" : "earn"), currency
   }' > demo.jsonl
   ```

2. Upload it, and set the id that it answers. The web client's *Imports* view
   uploads it too, and shows its progress:

   ```bash
   curl http://localhost:4000/api/v1/imports -H "Authorization: Bearer $KEY" \
     -H 'Content-Type: application/jsonl' --data-binary @demo.jsonl
   export IMPORT_ID=...
   ```

3. It takes about half a minute. Meanwhile, kill the server, with no time to
   stop in order:

   ```bash
   kill -9 "$(lsof -ti tcp:4000 -sTCP:LISTEN)"
   ```

4. Start it again, with `mix phx.server`, and follow the import. It goes on from
   where it was, without uploading anything:

   ```bash
   curl "http://localhost:4000/api/v1/imports/$IMPORT_ID" \
     -H "Authorization: Bearer $KEY"
   ```

5. Once `completed`, `appliedRows` is 10,200 and `failedRows` 0. Half of the
   operations earn 10 points and half redeem them, so a lost or repeated one
   would leave a balance other than the customer's of before. As an operator,
   check that the ledger reconciles:

   ```bash
   curl http://localhost:4000/api/v1/operator/reconciliation \
     -H "Authorization: Bearer $OPERATOR_TOKEN"
   ```

   `reconciled` is `true`, with no discrepancies. Uploading `demo.jsonl` again
   moves no points.
