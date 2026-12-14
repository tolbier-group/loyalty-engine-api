# Audit use cases

The use cases of the `Audit` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`audit_use_cases.pdf`](audit_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Audit` context keeps an append-only log of who did what, for which
partner, on which subject, and when (D57). Every use case of the other
contexts that changes state records its action together with its change, in
the same transaction (D74), and operators read the log.

Its facade is `LoyaltyEngine.Audit`. It depends only on `Infrastructure`, for
transactions, pages, and configuration; every context that records depends
on it, and it calls none of them. It exports two structs:
`LoyaltyEngine.Audit.Actor`, who makes a change, a user or an API key by
public id with its email or name, or a system actor it declares with a fixed
id, `Audit.Actor.seed/0` and `Audit.Actor.release/0`; and
`LoyaltyEngine.Audit.Entry`, an entry of the log.

The store implements its two ports, one per use case:
`Audit.Ports.EntryRecorder` and `Audit.Ports.EntryCatalog`, both in
`Audit.Adapters.Ecto.EntryStore`. The log's route admits only operators
(D49).

The log records 20 actions, each from the use case that makes the change:

| Context | Actions | Subject |
| --- | --- | --- |
| `Members` | `member_enrolled`, `member_renamed` | The member; each renaming |
| `Ledger` | `points_earned`, `points_redeemed`, `transaction_reversed` | The transaction |
| `Partners` | `partner_onboarded`, `user_invited` | The partner; the user |
| `Identity` | `api_key_created`, `api_key_allowed_ips_set`, `api_key_revoked`, `api_key_archived` | The key |
| | `personal_token_created`, `personal_token_revoked` | The token |
| | `operator_invited`, `operator_revoked`, `signed_in_with_demo_link` | The user, each time |
| `Webhooks` | `webhook_endpoint_set`, `webhook_secret_rotated`, `webhook_event_redelivered` | Each time |
| `Imports` | `import_created` | The import |

```mermaid
flowchart LR
  Contexts[The other contexts' use cases]
  Operator[Operator]

  subgraph Audit[Audit]
    AUD1([AUD-1 Record a change])
    AUD2([AUD-2 List the log])
  end

  Contexts --> AUD1
  Operator --> AUD2
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| AUD-1 Record a change | The use cases of the other contexts | Every use case that changes state | `RecordAction` |
| AUD-2 List the log | Operator | `GET /api/v1/operator/audit-entries` | `ListEntries` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Audit.UseCases.*`, a port within `Audit.Ports.*`, and an adapter within
`Audit.Adapters.*`.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| AUD-1 | `RecordAction.call/4` | `EntryRecorder` | `Ecto.EntryStore.insert_entry/1` |
| AUD-2 | `ListEntries.call/2` | `EntryCatalog` | `Ecto.EntryStore.list_entries/2` |

## AUD-1. Record a change

A use case of another context makes its change and records it in the log,
both or neither.

- **Actor:** the use cases of `Members`, `Ledger`, `Identity`, `Partners`,
  `Webhooks`, and `Imports` that change state, on behalf of the actor their
  facade function takes: a user, an API key, or a system actor.
- **Entry points:** each use case module that changes state, such as
  `Members.UseCases.EnrolMember`, `Ledger.UseCases.Movements.EarnPoints`, or
  `Identity.UseCases.ManageApiKeys`; `ChangesByActorTest` fails when a module
  outside a `use_cases` directory calls it (D74).
- **Facade:** `Audit.record_with/4`.
- **Module:** `Audit.UseCases.RecordAction`.
- **Ports:** `EntryRecorder`, in `Ecto.EntryStore.insert_entry/1`.
- **Trigger:** a facade function that changes state is called, from the API,
  an import, a job, a task, or the console.
- **Input:** the action, one of `Audit.Entry`'s 20; the actor, an
  `Audit.Actor`; the change, a function that runs the whole use case, its
  checks and reads too, and returns `{:ok, result}` or `{:error, reason}`;
  and `entry_of`, a function of the result that gives the partner's public
  id or `nil`, the subject, `{type, public_id}` or `{type, :each_time}`, and
  the details (D58), or `:unchanged`.
- **Output:** the change's own result, `{:ok, result}` or
  `{:error, reason}`; recording adds nothing to it.
- **Preconditions:** the change does nothing irreversible before the commit:
  emails, HTTP calls, and webhooks wait for it through
  `Infrastructure.Transaction.after_commit/1` or a job.

```mermaid
sequenceDiagram
  participant U as A use case
  participant R as Audit
  participant DB as PostgreSQL

  U->>R: record_with(action, actor, change, entry_of)
  R->>DB: begin, or join the caller's transaction
  R->>U: change.()
  U->>DB: the use case's reads and writes
  U-->>R: {:ok, result}
  R->>R: entry_of.(result)
  R->>DB: insert the entry, or nothing on the same one
  R->>DB: commit
  R-->>U: {:ok, result}
```

**Main flow:**

1. `Infrastructure.Transaction.run/1` opens a transaction, or joins the
   caller's, such as an import's row or a partner's onboarding.
2. The change runs whole inside it.
3. On `{:ok, result}`, `entry_of` gives the partner, the subject, and the
   details; a subject `{type, :each_time}` gets a new id of its own, so the
   action is recorded each time.
4. The store inserts the entry with the actor's type, id, and label, as they
   are now, and does nothing when the same action, subject, and partner are
   already recorded.
5. The outermost transaction commits the change and its entry together, then
   runs the jobs it deferred.

**Alternative flows and errors:**

- **A rejected change,** `{:error, reason}`, rolls back and records nothing;
  the caller gets its error.
- **`:unchanged`,** such as a name set to the one it had: the change commits
  and nothing is recorded.
- **An entry that cannot be stored,** such as an actor's label over 255
  characters, raises and rolls the change back with it.

**Postconditions:**

- Every change that committed has its entry, with the actor and the details
  as they were then, and no rejected change has one.
- The entry is never updated or deleted: a trigger rejects both.

**Example:** an earn's entry, as AUD-2 shows it:

```json
{"type": "auditEntries", "id": "b7e2…",
 "attributes": {"action": "points_earned",
   "occurredAt": "2026-12-14T10:02:31.512Z",
   "actor": {"type": "apiKeys", "id": "4c1f…", "label": "Till 3"},
   "partner": {"id": "5d2a…", "name": "Coffee Club"},
   "subject": {"type": "transactions", "id": "e90b…"},
   "details": {"member": {"id": "8b0e…", "email": "ada@example.com"},
     "amount": 120, "currency": "BEANS", "program": "Coffee Club"}}}
```

**Tables and other contexts:**

- **Tables:** `audit.entries`, in the caller's transaction.
- **Other contexts:** called by the six that change state; it calls none.
- **Review.** An action recorded once per subject keeps only its first
  time: `ManageApiKeys` records `api_key_allowed_ips_set` with the key as
  its subject, so changing a key's ranges again commits the change and
  records nothing. A subject `{:api_key, :each_time}` would record each one.
- **Note.** The entry is inserted inside the change's transaction, so the
  rows the change locks stay locked for one more insert.

## AUD-2. List the log

An operator reads who did what, newest first, for every partner or for one.

- **Actor:** an operator.
- **Entry points:** `GET /api/v1/operator/audit-entries`, with
  `filter[partner]`, `page[number]`, and `page[size]`, in
  `LoyaltyEngineApi.Operator.AuditEntries.Controller`.
- **Facade:** `Audit.list_entries/2`.
- **Module:** `Audit.UseCases.ListEntries`.
- **Ports:** `EntryCatalog`, in `Ecto.EntryStore.list_entries/2`.
- **Trigger:** an operator reviews what happened, on the platform or for a
  partner.
- **Input:** the page: `page[number]`, from 1, and `page[size]`, from 1 to
  100, 20 by default (D18); and the filter's optional `partner_id`, a
  partner's public id.
- **Output:** a listing of `entries`, `Audit.Entry`, with `total` and
  `page`. The API answers `200` with the `auditEntries` resources: `action`,
  `occurredAt`, `actor` with its type, id, and label, `partner` with its id
  and name or `null`, `subject`, and `details` in camelCase; and the page
  links, which keep the filter, and `meta.total`.
- **Preconditions:** the caller is an operator; any other user answers `403`
  `operator_required`, and an API key never reaches the route (D49).

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant R as Audit
  participant P as Partners
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/audit-entries
  A->>R: list_entries(page, filter)
  R->>DB: select a page of entries, newest first, and count them
  R-->>A: the page and its total
  A->>P: list_partners_by_ids(partner_ids)
  A-->>O: 200, the entries with their partners' names
```

**Main flow:**

1. `Infrastructure.Page.new/1` validates the page (D18).
2. The store reads a page of entries, newest first by their internal id, of
   one partner when the filter names it, and counts them all.
3. The API names each entry's partner through
   `Partners.list_partners_by_ids/1`, in one lookup, and answers `200`.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, `400`; another filter or parameter
  answers `400` `bad_request` (D17).
- **A partner id that is not a UUID** matches no entry: an empty page, not
  an error.

**Postconditions:**

- Nothing changes.

**Example:** `GET /api/v1/operator/audit-entries` with
`filter[partner]=5d2a…` answers, with each resource as in AUD-1:

```json
{"data": [{"type": "auditEntries", "id": "b7e2…", "attributes": {}}],
 "links": {"first": "…?filter[partner]=5d2a…&page[number]=1&page[size]=20",
   "prev": null, "next": null,
   "last": "…?filter[partner]=5d2a…&page[number]=1&page[size]=20"},
 "meta": {"total": 1}}
```

**Tables and other contexts:**

- **Tables:** `audit.entries`.
- **Other contexts:** the API reads the partners' names from `Partners`.
- **Note.** An entry keeps the actor's label and the details as they were
  then, so a renamed key or a changed email shows its old value; only the
  partner's name is read now.
- **Note.** The log keeps emails with no time limit, in `actor_label` and in
  `details`, and its trigger forbids deleting them, which the data model
  raises for review.
