# Imports use cases

The use cases of the `Imports` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`imports_use_cases.pdf`](imports_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Imports` context takes a partner's JSON Lines file of customers and of
operations on them (D68). Accepting the file stores it as an import with its
rows pending; a Broadway pipeline then applies them in the background, the
customers before the operations and each customer's rows in their order,
through the `Members` and `Ledger` facades, as the actor that uploaded the
file. Storing the outcomes of the last rows completes the import and records
its webhook event. [The imports walkthrough](../IMPORTS_WALKTHROUGH.md)
follows one file from end to end.

Its facade is `LoyaltyEngine.Imports`. It depends on `Audit`, to record
accepting a file, and on `Members` and `Ledger`, to apply the rows; none
calls it back. `Webhooks` hears of a completed import only through
`Bridges.ImportWebhooks`, which implements its port `CompletionNotifier`
(D62). Accepting a file takes its actor, a user or an API key, records the
change in the audit log in the same transaction (D74), and keeps the actor
with the import for its rows.

The adapters implement its ports: `Imports.Adapters.Ecto.ImportStore`
stores the imports and their rows and serves them as a queue, and
`Imports.Adapters.Postgres.RowArrivals` wakes the pipeline when rows are
stored. `Imports.PipelineSupervisor` supervises `Imports.Pipeline`, its
producer, `Imports.Pipeline.Producer`, and its watchdog, and starts them all
again when one dies. The imports routes act for the partner of the request's
scope, with an API key too (D72).

```mermaid
flowchart TB
  Partner[Partner]
  Pipeline[Imports pipeline]

  subgraph Imports[Imports]
    IMP1([IMP-1 Accept a file])
    IMP2([IMP-2 Apply a row])
    IMP3([IMP-3 Apply a customer])
    IMP4([IMP-4 Apply an operation])
    IMP5([IMP-5 Settle the rows])
    IMP6([IMP-6 Review the imports])
  end

  Members[Members]
  Ledger[Ledger]
  Webhooks[Webhooks]

  Partner --> IMP1 & IMP6
  Pipeline --> IMP2 & IMP5
  IMP2 --> IMP3 & IMP4
  IMP3 --> Members
  IMP4 --> Members & Ledger
  IMP5 --> Webhooks
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| IMP-1 Accept a file | Partner | `POST /api/v1/imports` | `AcceptFile` |
| IMP-2 Apply a row | Imports pipeline | A processor's pending row | `ApplyRow` |
| IMP-3 Apply a customer | IMP-2 | A customer row | `ApplyCustomer` |
| IMP-4 Apply an operation | IMP-2 | An operation row | `ApplyOperation` |
| IMP-5 Settle the rows | Imports pipeline | A batch of outcomes, a failed row | `SettleRows` |
| IMP-6 Review the imports | Partner | `GET /api/v1/imports`, an import, its rows | `ReviewImports` |

Each function of a use case module, which a facade function delegates to or
the pipeline calls, calls its ports through their adapters: one row per
adapter function, which implements the port's callback of the same name. A
function is named within `Imports.UseCases.*`, a port within
`Imports.Ports.*`, and an adapter within `Imports.Adapters.*`. A blank cell
repeats the one above. IMP-2, IMP-3, and IMP-4 call no port: they apply the
rows through the other contexts' facades.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| IMP-1 | `AcceptFile.call/3` | `ImportRecorder` | `Ecto.ImportStore.insert_import/2` |
| IMP-5 | `SettleRows.call/1` | `RowQueue` | `Ecto.ImportStore.settle/1` |
| | | `CompletionNotifier` | `Bridges.ImportWebhooks.notify/1` |
| IMP-6 | `ReviewImports.list/2` | `ImportHistory` | `Ecto.ImportStore.list_imports/2` |
| | `ReviewImports.fetch/2` | `ImportHistory` | `Ecto.ImportStore.fetch_import/2` |
| | `ReviewImports.list_rows/4` | `ImportHistory` | `Ecto.ImportStore.list_rows/3` |

Three functions of the facade and two callbacks of its ports serve no use
case of their own:

- **Not a use case:** `Imports.max_bytes/0`, `Imports.max_lines/0`, and
  `Imports.max_line_bytes/0`, the limits of a file, in
  `Imports.ImportFile`: the largest file and its most lines, configured
  (D70), and the longest line, fixed. Reading a file applies them, the
  controller reads the body up to the first and names them in its errors,
  and the settings publish them.
- **Not a use case:** `RowQueue.list_pending/2`, in
  `Ecto.ImportStore.list_pending/2`, which the pipeline's producer calls to
  read the rows its processors demand; and `RowArrivals.child_spec/1`, in
  `Postgres.RowArrivals`, which the pipeline's supervisor starts. They feed
  IMP-2 and belong to the pipeline, not to a use case.

## IMP-1. Accept a file

A partner uploads a file of its customers and of operations on them, which
is stored whole as an import whose rows wait to be applied.

- **Actor:** a partner, through its systems with an API key, or its users or
  an operator acting for it.
- **Entry points:** `POST /api/v1/imports`, in
  `LoyaltyEngineApi.Imports.Controller`, with the file as its body and the
  content type `application/jsonl`.
- **Facade:** `Imports.read_file/1` and `Imports.accept_file/3`.
- **Module:** `Imports.UseCases.AcceptFile`.
- **Ports:** `ImportRecorder`, in `Ecto.ImportStore.insert_import/2`.
- **Trigger:** a partner brings its customers and their points from another
  system, or sends a day's movements at once.
- **Input:** the partner's public id; the file, one JSON object a line: a
  `customer` record, with `customerReference` and optional `name` and
  `email`, or an `operation` record, with `customerReference`, `operationId`
  of 1 to 200 printable ASCII characters, `type` `earn` or `redeem`,
  `currency`, an integer `amount`, and an optional `externalReference`; and
  the actor, a user or an API key.
- **Output:** `{:ok, import}`, an `Imports.Import`, `processing`. The API
  answers `202` with the `imports` resource: `status`, `totalRows`,
  `pendingRows`, `appliedRows`, `failedRows`, and `insertedAt`.
- **Preconditions:** the file is at most 10 MB and 50,000 lines by default,
  each line at most 10,000 bytes, and its customers come before its
  operations.

```mermaid
sequenceDiagram
  participant P as Partner
  participant A as API
  participant I as Imports
  participant DB as PostgreSQL

  P->>A: POST /api/v1/imports, the file
  A->>A: read the body, up to the largest file
  A->>I: read_file(content)
  I-->>A: the rows, or why the file is rejected
  A->>I: accept_file(partner_id, rows, actor)
  I->>DB: begin
  I->>DB: insert the import and its rows, pending
  I->>DB: insert the audit entry
  I->>DB: commit, which wakes the pipeline
  A-->>P: 202, the import, processing
```

**Main flow:**

1. The API reads the body up to the largest file.
2. `Imports.ImportFile.parse/1` reads it a line at a time, skipping blank
   lines and a byte order mark, and checks only the shape of each record:
   its fields are there and of the right type. Values that break a rule of
   the members or the ledger are the outcome of their rows (IMP-3, IMP-4).
3. Through `Audit.record_with/4`, the use case builds the import with the
   partner, the actor, and the number of rows, and the store inserts it,
   `processing`, with its rows, `pending`, 5,000 at a time; it records
   `import_created` with the number of rows (D74).
4. At the commit, `pg_notify` wakes the pipeline's producer (IMP-2).
5. The API answers `202` with the import.

**Alternative flows and errors:**

- **Too large:** `413` `file_too_large` or `too_many_lines`.
- **Not valid:** `422` with the first invalid line's number: `invalid_json`,
  `line_too_long`, `unknown_record`, `customer_after_operation`, or
  `invalid_field`; or `empty_file`.
- **Another content type:** `415`; **a query parameter:** `400`.
- **A rejected file** stores nothing: no import, rows, or audit entry.

**Postconditions:**

- The import has every row of the file, by line, all pending, and keeps its
  actor, as whom its rows are applied.

**Example:**

```http
POST /api/v1/imports
Content-Type: application/jsonl

{"record":"customer","customerReference":"C-1","name":"Ada","email":"ada@example.com"}
{"record":"operation","customerReference":"C-1","operationId":"op-1","type":"earn","currency":"ACME","amount":100}
```

```json
{"data": {"type": "imports", "id": "6a0d2f4e-…", "attributes": {
  "status": "processing", "totalRows": 2, "pendingRows": 2,
  "appliedRows": 0, "failedRows": 0, "insertedAt": "2026-12-14T10:00:00Z"}}}
```

**Tables and other contexts:**

- **Tables:** `imports.imports`, `imports.rows`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4` for the audit entry.

- **Review.** Nothing limits the files a partner has in flight, and the
  producer takes the pending rows oldest first across partners, so one
  partner's large files delay the rows of the others until they are done.

## IMP-2. Apply a row

A processor of the pipeline applies one pending row and gives its outcome,
which IMP-5 stores.

- **Actor:** the imports pipeline, through one of its processors.
- **Entry points:** `Imports.Pipeline.handle_message/3`, for each row that
  `Imports.Pipeline.Producer` reads.
- **Facade:** none; only the pipeline runs it.
- **Module:** `Imports.UseCases.ApplyRow`.
- **Ports:** none.
- **Trigger:** the producer reads the pending rows its processors demand,
  when rows are stored, when its own rows are acknowledged, or at its slow
  poll.
- **Input:** an `Imports.Row` with its import.
- **Output:** an `Imports.Outcome`: `:applied` for a customer,
  `{:applied, transaction_id}` for an operation, or `{:failed, reason}`.
- **Preconditions:** the rows are partitioned by partner and customer, so
  one processor applies a customer's rows in their order; an operation is
  read only once no customer of its import is pending.

```mermaid
sequenceDiagram
  participant P as Pipeline
  participant R as ApplyRow
  participant C as ApplyCustomer, ApplyOperation
  participant DB as PostgreSQL

  P->>R: call(row)
  R->>C: apply the customer or the operation
  C->>DB: through the Members and Ledger facades
  alt an unexpected error
    R->>C: up to three attempts in all
  end
  R-->>P: the outcome
  P->>DB: a failed row's outcome, at once (IMP-5)
```

**Main flow:**

1. The use case applies a customer row through IMP-3 and an operation row
   through IMP-4.
2. `Infrastructure.Outage.wait_out/1` waits, however long, while the
   database is unavailable: that is no error of the row.
3. It gives the outcome, without storing it; the pipeline stores a failed
   one at once, before the customer's next row, and the batcher the rest.

**Alternative flows and errors:**

- **An unexpected error,** such as a bug, is logged and tried again after
  100 and then 200 ms, while the customer's later rows wait; after three
  attempts the row fails with `internal_error`.
- **A crash of a stage** stops the whole pipeline, and its supervisor
  starts it again; the rows whose outcome was not stored are read again.

**Postconditions:**

- Applying a row again changes nothing: the customer is known with the same
  name, and the operation's key gives its first transaction.

**Example:** the outcomes of the walkthrough's rows: `:applied` for Ada,
`{:failed, "email_invalid_format"}` for Eve, `{:applied, "9e1f…"}` for
Ada's earn, and `{:failed, "unknown_customer"}` for Eve's.

**Tables and other contexts:**

- **Tables:** none of its own; IMP-3 and IMP-4 write through `Members` and
  `Ledger`.
- **Other contexts:** through IMP-3 and IMP-4.

- **Review.** The rows are applied as the actor kept with the import, even
  if that API key is revoked or that user is removed after the upload.

## IMP-3. Apply a customer

A customer row enrols an unknown customer of the partner, or renames a known
one.

- **Actor:** IMP-2, for a row of record `customer`.
- **Entry points:** `Imports.UseCases.ApplyRow`.
- **Facade:** none; only IMP-2 runs it.
- **Module:** `Imports.UseCases.ApplyCustomer`.
- **Ports:** none.
- **Trigger:** the pipeline reaches a customer row.
- **Input:** the row's `customerReference`, `name`, and `email`, a blank
  value counting as missing, and the import's actor, from
  `Imports.Import.actor/1`.
- **Output:** `:applied`, or `{:failed, reason}`.
- **Preconditions:** none; the values are checked by `Members`.

```mermaid
sequenceDiagram
  participant R as ApplyRow
  participant C as ApplyCustomer
  participant M as Members

  R->>C: call(row)
  C->>M: fetch_member_by_reference(partner_id, reference)
  alt an unknown customer
    C->>M: enrol(partner_id, attrs, actor, notify: false)
  else a known one, with the same email or none
    C->>M: rename(enrolment, name, actor)
  end
  C-->>R: the outcome
```

**Main flow:**

1. `Members.fetch_member_by_reference/2` looks for the partner's customer of
   that reference (MEM-4).
2. An unknown one is enrolled with `Members.enrol/4`, without a notice, as
   the import's actor (MEM-1).
3. A known one is renamed with `Members.rename/3`, as the import's actor
   (MEM-2), when the row has a name; its email, if any, must be the
   member's, in any case.

**Alternative flows and errors:**

- **Invalid values:** the code of the first invalid field, in the order
  reference, name, email, such as `email_invalid_format` or
  `name_required`.
- **Another email:** `email_mismatch`; the enrolment does not change.
- **Already enrolled:** another reference of the partner has the member of
  that email: `already_enrolled`.
- **A known customer without a name** is applied and changes nothing.
- **Any other error** raises, and IMP-2 tries it again.

**Postconditions:**

- The partner has one enrolment of the reference, with the row's name; an
  enrolment or a renaming is in the audit log as the import's actor.

**Example:** Bob, known as `C-2` with `bob@example.com`, comes as
`{"record":"customer","customerReference":"C-2","name":"Robert",
"email":"bob@example.com"}`, and is renamed Robert: `:applied`.

**Tables and other contexts:**

- **Tables:** through `Members`: `members.members`, `members.enrolments`,
  `ledger.wallets`, and `audit.entries`.
- **Other contexts:** `Members.fetch_member_by_reference/2`,
  `Members.enrol/4`, and `Members.rename/3`.

## IMP-4. Apply an operation

An operation row earns or redeems points for a customer of the partner.

- **Actor:** IMP-2, for a row of record `operation`.
- **Entry points:** `Imports.UseCases.ApplyRow`.
- **Facade:** none; only IMP-2 runs it.
- **Module:** `Imports.UseCases.ApplyOperation`.
- **Ports:** none.
- **Trigger:** the pipeline reaches an operation row, once the customers of
  its import are settled.
- **Input:** the row's `customerReference`, `operationId`, `type`,
  `currency`, `amount`, and `externalReference`, and the import's actor.
- **Output:** `{:applied, transaction_id}`, or `{:failed, reason}`.
- **Preconditions:** the partner has a program in the currency.

```mermaid
sequenceDiagram
  participant R as ApplyRow
  participant O as ApplyOperation
  participant M as Members
  participant L as Ledger

  R->>O: call(row)
  O->>M: fetch_member_by_reference(partner_id, reference)
  O->>L: fetch_wallet_id(member_id)
  O->>L: earn_points or redeem_points, notify: false
  L-->>O: the transaction, or why not
  O-->>R: the outcome
```

**Main flow:**

1. `Members.fetch_member_by_reference/2` finds the customer (MEM-4).
2. `Ledger.fetch_wallet_id/1` gives the member's wallet, opened with them.
3. `Ledger.earn_points/4` or `Ledger.redeem_points/4` moves the points as
   the import's actor, without a webhook event, with the idempotency key
   `import:<partner>:<operationId>`.
4. The outcome keeps the transaction's public id.

**Alternative flows and errors:**

- **Unknown customer:** `unknown_customer`.
- **Invalid values:** the code of the first invalid field, in the order
  currency, amount, external reference, such as `amount_not_positive`.
- **Rejected by the ledger:** `program_not_found`,
  `idempotency_key_reused`, or `insufficient_balance`.
- **The same `operationId` again,** in this file or a later one, with the
  same values, gives its first transaction and moves nothing.

**Postconditions:**

- The ledger has the movement once, balanced, with its audit entry as the
  import's actor; the row keeps its transaction.

**Example:** Ada's earn, `{"record":"operation","customerReference":"C-1",
"operationId":"op-1","type":"earn","currency":"ACME","amount":100}`, is
`{:applied, "9e1f…"}`, and uploading it again gives the same transaction.

**Tables and other contexts:**

- **Tables:** through `Ledger`: `ledger.transactions`, `ledger.entries`,
  `ledger.accounts`, and `audit.entries`.
- **Other contexts:** `Members.fetch_member_by_reference/2`,
  `Ledger.fetch_wallet_id/1`, `Ledger.earn_points/4`, and
  `Ledger.redeem_points/4`.

- **Note.** An import never reverses: a partner reverses a movement of an
  import through `POST /api/v1/transactions/:transaction_id/reversal`.

## IMP-5. Settle the rows

The pipeline stores the outcomes of rows, adds them to their imports'
progress, and completes and notifies each import left without pending rows.

- **Actor:** the imports pipeline: its batcher, and a processor for a failed
  row.
- **Entry points:** `Imports.Pipeline.handle_batch/4` and, for a failed
  row, `Imports.Pipeline.handle_message/3`.
- **Facade:** none; only the pipeline runs it.
- **Module:** `Imports.UseCases.SettleRows`.
- **Ports:** `RowQueue`, in `Ecto.ImportStore.settle/1`;
  `CompletionNotifier`, in `Bridges.ImportWebhooks.notify/1`.
- **Trigger:** a batch of outcomes fills or times out, or a row fails.
- **Input:** the rows with their outcomes.
- **Output:** `:ok`.
- **Preconditions:** the rows were read pending.

```mermaid
sequenceDiagram
  participant P as Pipeline
  participant S as SettleRows
  participant W as Webhooks
  participant DB as PostgreSQL

  P->>S: call(outcomes)
  S->>DB: begin
  S->>DB: update the pending rows and their imports' counts
  S->>DB: complete the imports without pending rows
  S->>W: notify each completed import
  W->>DB: insert the import.completed event and its job
  S->>DB: commit
  S-->>P: :ok
```

**Main flow:**

1. In one transaction, which waits out an unavailable database, the store
   sets the status, reason, and transaction of each row still pending.
2. It adds the applied and failed rows to their imports, locked in order,
   and completes those left without pending rows.
3. For each completed import, `Bridges.ImportWebhooks` records its
   `import.completed` event through `Webhooks.record_import/1` (WHK-3), in
   the same transaction.

**Alternative flows and errors:**

- **A row already settled** keeps its outcome and is not counted again.
- **A failed notice** rolls back the transaction: the rows stay pending and
  are applied again, which changes nothing.
- **A failed row** is settled with `SettleRows.insist/1`, which tries again
  after any error, however long, so no later row of its customer overtakes
  it.

**Postconditions:**

- An import's counts match its rows; a completed one has none pending and
  exactly one `import.completed` event.

**Example:** the import of IMP-1 once both rows are applied:

```json
{"data": {"type": "imports", "id": "6a0d2f4e-…", "attributes": {
  "status": "completed", "totalRows": 2, "pendingRows": 0,
  "appliedRows": 2, "failedRows": 0, "insertedAt": "2026-12-14T10:00:00Z"}}}
```

**Tables and other contexts:**

- **Tables:** `imports.rows`, `imports.imports`, and, through `Webhooks`,
  `webhooks.events` and `oban.oban_jobs`.
- **Other contexts:** `Webhooks.record_import/1`, through
  `Bridges.ImportWebhooks`.

## IMP-6. Review the imports

A partner lists its imports, follows the progress of one, and sees what each
of its rows did.

- **Actor:** a partner, through its systems or its users.
- **Entry points:** `GET /api/v1/imports`, `GET /api/v1/imports/:id`, and
  `GET /api/v1/imports/:import_id/rows`, with `filter[status]`, in
  `LoyaltyEngineApi.Imports.Controller`.
- **Facade:** `Imports.list_imports/2`, `Imports.fetch_import/2`, and
  `Imports.list_rows/4`.
- **Module:** `Imports.UseCases.ReviewImports`.
- **Ports:** `ImportHistory`, in `Ecto.ImportStore.list_imports/2`,
  `Ecto.ImportStore.fetch_import/2`, and `Ecto.ImportStore.list_rows/3`.
- **Trigger:** the partner waits for an import to complete, or looks for the
  rows that failed, to fix and upload them again.
- **Input:** the partner's public id; the page; an import's public id; and
  the rows' optional status: `pending`, `applied`, or `failed`.
- **Output:** a page of `Imports.Import`, newest first; one import; or a
  page of its `Imports.Row`, by line. The API answers `200` with the
  `imports` resources, or the `importRows`: `line`, `record`,
  `customerReference`, `data`, `status`, `reason`, and `transactionId`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant P as Partner
  participant A as API
  participant I as Imports
  participant DB as PostgreSQL

  P->>A: GET /api/v1/imports/:import_id/rows
  A->>I: list_rows(partner_id, id, filter, page)
  I->>I: validate the page
  I->>DB: select the partner's import
  I->>DB: select a page of its rows, by line
  A-->>P: 200, the rows and their links
```

**Main flow:**

1. Listing validates the page and reads the partner's imports, newest first,
   with their total.
2. Fetching reads the partner's import of the public id, with its counts.
3. Listing rows validates the page, fetches the import, and reads a page of
   its rows by line, all or those of the status; the import's counts give
   the total, so no row is counted.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, `400`; **an unknown status:** `400`.
- **Unknown import,** another partner's, or an id that is not a UUID:
  `404`.

**Postconditions:**

- Nothing changes.

**Example:** `GET /api/v1/imports/:import_id/rows` with
`filter[status]=failed`, for the walkthrough's file, answers:

```json
{"data": [{"type": "importRows", "id": "6a0d2f4e-…:3", "attributes": {
  "line": 3, "record": "customer", "customerReference": "C-3",
  "data": {"name": "Eve", "email": "not an email"}, "status": "failed",
  "reason": "email_invalid_format", "transactionId": null}}],
 "links": {"first": "…/rows?filter[status]=failed&page[number]=1&page[size]=20"},
 "meta": {"total": 1}}
```

**Tables and other contexts:**

- **Tables:** `imports.imports`, `imports.rows`.
- **Other contexts:** none.

- **Note.** A page of rows is as of when the import was read: rows settled
  in between may move between the pages of a status.
