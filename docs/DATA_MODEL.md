# Data model

This document describes the data structures, fields, relationships, and
invariants of the domain, as they exist today.
See [the design decisions](DECISIONS.md) for the reasoning. For print,
[the printable data model](data-model/data_model.md) gives the diagram and
every column, index, and rule, sheet by sheet, with review comments, also as
[an A4 PDF](data-model/data_model.pdf). A test keeps it and its diagram in
step with the migrations, as [the development guide](DEVELOPMENT.md#printable-data-model)
explains.

## Current state

The domain has seven contexts, and each owns its tables, in a PostgreSQL
schema named after it since step 11.10 (D69):

| Context | Schema | Tables | Since |
| --- | --- | --- | --- |
| `Members` | `members` | `members`, `enrolments` | Step 5.2 for `members`, step 7.7 for `enrolments` |
| `Ledger` | `ledger` | `wallets`, `programs`, `accounts`, `transactions`, `entries`, `reversal_reasons` | Step 5.2 for `wallets`, step 6.10 for `reversal_reasons`, step 6.7 for the rest |
| `Identity` | `identity` | `users`, `users_tokens`, `api_keys`, `user_members` | Step 7.5; step 7.8 for `api_keys`; step 9.3 for `user_members` |
| `Partners` | `partners` | `partners` | Step 7.6 |
| `Audit` | `audit` | `entries` | Step 7.21 |
| `Webhooks` | `webhooks` | `endpoints`, `events`, `attempts`, and Oban's `oban_jobs` and `oban_peers` in the `oban` schema | Step 8.2 |
| `Imports` | `imports` | `imports`, `rows` | Step 10.2 |

A table's name does not repeat its schema's: the audit log is `audit.entries`,
not `audit_entries`, and an import's rows are `imports.rows`. Each Ecto schema
sets its `@schema_prefix`, and SQL written by hand names the schema, such as
`ledger.entries`, since the search path holds only `public`. Oban's tables
keep their names in an `oban` schema, which Oban's `prefix` option names, and
only Ecto's `schema_migrations` stays in `public`. The ledger's trigger
functions live in `ledger` and qualify the tables they read; the append-only
triggers of the audit log and of webhook attempts call functions in their own
schemas.

Partners own programs, users, API keys, a webhook endpoint, and imports, and
enrol customers, each linked to a global member with one wallet. The
operations of a partner reach only its programs and its enrolments (D45,
D46). A signed-in member reads their own wallets and movements in every
program (D67), and operators read every partner and reconcile the whole
ledger (D34, D49). The `Health` capability does not persist data.

[D16](DECISIONS.md#d16-model-members-and-wallets-in-one-members-context) chose
the fields and identifiers of members and wallets, and
[D19](DECISIONS.md#d19-split-members-and-wallets-into-the-accounts-and-loyalty-contexts)
split them into two contexts, then named `Accounts` and `Loyalty` and renamed
`Members` and `Ledger` in steps 6.3 and 6.4 (D25, D26). Migrations live in
`apps/loyalty_engine/priv/repo/migrations/`.

## Complete model

Every stored class, with its table's columns, in a frame per context, which is
also its PostgreSQL schema (D69). An arrow goes from the class referred to
towards the one that holds the foreign key, with a dashed line across contexts.
`Audit.Entry` has none: it keeps copies of the ids. The sections below give the
rules of each context.

```mermaid
---
config:
  class:
    hideEmptyMembersBox: true
---
classDiagram
  direction TB

  namespace Partners {
    class Partner:::partners {
      bigint id PK
      uuid public_id UK
      text name UK
      timestamp inserted_at
    }
  }

  namespace Members {
    class Member:::members {
      bigint id PK
      uuid public_id UK
      text email UK
      timestamp inserted_at
      timestamp updated_at
    }
    class Enrolment:::members {
      bigint id PK
      uuid partner_id FK
      bigint member_id FK
      text customer_reference
      text name
      timestamp inserted_at
      timestamp updated_at
    }
  }

  namespace Identity {
    class User:::identity {
      bigint id PK
      uuid public_id UK
      text email UK
      boolean operator
      uuid partner_id FK, nullable
      timestamp last_signed_in_at nullable
      timestamp inserted_at
      timestamp updated_at
    }
    class UserToken:::identity {
      bigint id PK
      uuid public_id UK
      bigint user_id FK
      text context
      bytea token_hash
      text name nullable
      text email nullable
      timestamp inserted_at
    }
    class UserMember:::identity {
      bigint id PK
      bigint user_id FK
      uuid member_id FK
      timestamp inserted_at
    }
    class ApiKey:::identity {
      bigint id PK
      uuid public_id UK
      uuid partner_id FK
      text lookup_id UK
      bytea secret_hash
      text name
      text[] allowed_ips
      timestamp last_used_at nullable
      timestamp revoked_at nullable
      timestamp archived_at nullable
      uuid created_by_user_id FK
      uuid revoked_by_user_id FK, nullable
      timestamp inserted_at
    }
  }

  namespace Ledger {
    class Program:::ledger {
      bigint id PK
      uuid public_id UK
      uuid partner_id FK
      text name
      text currency UK
      timestamp inserted_at
    }
    class Wallet:::ledger {
      bigint id PK
      uuid public_id UK
      uuid member_id FK, UK
      timestamp inserted_at
    }
    class Account:::ledger {
      bigint id PK
      uuid public_id UK
      bigint program_id FK
      text kind
      bigint wallet_id FK, nullable
      bigint balance nullable
      timestamp inserted_at
      timestamp updated_at
    }
    class LedgerEntry["Entry"]:::ledger {
      bigint id PK
      bigint transaction_id FK
      bigint account_id FK
      bigint amount
      timestamp inserted_at
    }
    class Transaction:::ledger {
      bigint id PK
      uuid public_id UK
      text type
      text external_reference nullable
      text idempotency_key UK
      bytea request_fingerprint
      bigint reverses_id FK, UK, nullable
      text reason FK, nullable
      uuid acted_by_user_id FK, nullable
      uuid acted_by_api_key_id FK, nullable
      timestamp inserted_at
    }
    class ReversalReason:::ledger {
      text code PK
      text name
      timestamp inserted_at
    }
  }

  namespace Imports {
    class Import:::imports {
      bigint id PK
      uuid public_id UK
      uuid partner_id FK
      text status
      integer total_rows
      integer applied_rows
      integer failed_rows
      uuid acted_by_user_id FK, nullable
      uuid acted_by_api_key_id FK, nullable
      varchar actor_label
      timestamp inserted_at
      timestamp updated_at
    }
    class Row:::imports {
      bigint id PK
      bigint import_id FK
      integer line
      text record
      text customer_reference
      jsonb data
      text status
      text reason nullable
      uuid transaction_id FK, nullable
    }
  }

  namespace Webhooks {
    class Endpoint:::webhooks {
      bigint id PK
      uuid partner_id FK, UK
      text url
      bytea secret
      boolean enabled
      timestamp inserted_at
      timestamp updated_at
    }
    class Event:::webhooks {
      bigint id PK
      text public_id UK
      uuid partner_id FK
      uuid transaction_id FK, UK, nullable
      uuid import_id FK, UK, nullable
      text type
      bytea payload
      text status
      timestamp inserted_at
      timestamp updated_at
    }
    class Attempt:::webhooks {
      bigint id PK
      bigint event_id FK
      integer number
      text url
      integer status_code nullable
      text error nullable
      integer duration_ms
      timestamp inserted_at
    }
  }

  namespace Audit {
    class AuditEntry["Entry"]:::audit {
      bigint id PK
      uuid public_id UK
      varchar action
      varchar actor_type
      uuid actor_id
      varchar actor_label
      uuid partner_id nullable
      varchar subject_type
      uuid subject_id
      jsonb details
      timestamp inserted_at
    }
  }

  Member "1" --> "0..*" Enrolment : enrolled as
  User "1" --> "0..*" UserToken : signs in with
  User "1" --> "0..*" UserMember : linked by
  User "0..1" --> "0..*" ApiKey : creates
  User "0..1" --> "0..*" ApiKey : revokes
  Program "1" --> "0..*" Account : has
  Wallet "0..1" --> "0..*" Account : holds
  Account "1" --> "0..*" LedgerEntry : receives
  Transaction "1" --> "1..*" LedgerEntry : has
  Transaction "0..1" --> "0..1" Transaction : reversed by
  ReversalReason "0..1" --> "0..*" Transaction : explains
  Import "1" --> "1..*" Row : has
  Event "1" --> "0..*" Attempt : delivered by

  Partner "1" ..> "0..*" Enrolment : enrols
  Partner "0..1" ..> "0..*" User : staffed by
  Partner "1" ..> "0..*" ApiKey : owns
  Partner "1" ..> "0..*" Program : owns
  Partner "1" ..> "0..*" Import : uploads
  Partner "1" ..> "0..1" Endpoint : notified at
  Partner "1" ..> "0..*" Event : notified of
  Member "1" ..> "0..*" UserMember : linked by
  Member "1" ..> "1" Wallet : owns
  User "0..1" ..> "0..*" Transaction : records
  ApiKey "0..1" ..> "0..*" Transaction : records
  User "0..1" ..> "0..*" Import : uploads
  ApiKey "0..1" ..> "0..*" Import : uploads
  Transaction "0..1" ..> "0..*" Row : applied by
  Transaction "0..1" ..> "0..1" Event : notified by
  Import "0..1" ..> "0..1" Event : notified by

  classDef partners fill:#fde68a,stroke:#b45309,color:#1f2937
  classDef members fill:#bbf7d0,stroke:#15803d,color:#1f2937
  classDef identity fill:#bfdbfe,stroke:#1d4ed8,color:#1f2937
  classDef ledger fill:#ddd6fe,stroke:#6d28d9,color:#1f2937
  classDef imports fill:#fed7aa,stroke:#c2410c,color:#1f2937
  classDef webhooks fill:#fbcfe8,stroke:#be185d,color:#1f2937
  classDef audit fill:#e5e7eb,stroke:#4b5563,color:#1f2937
```

## Members context

### Member

A person who participates in the loyalty programmes, global to the platform
(D42). Since step 7.7 the member keeps only its email; what each partner gave
is in its enrolment (D46).

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; never leaves the `Members` context |
| `public_id` | UUID | Required, unique, generated by the application; the identity used by the domain contract and the API |
| `email` | text | Required, the first enrolment's email, unique without regard to case; it links later enrolments |
| `inserted_at`, `updated_at` | UTC timestamps | Set on creation |

### Enrolment

A partner's customer: the link between a partner and a member, with what the
partner gave (D46). A partner sees its members only through them.

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; orders a partner's members |
| `partner_id` | UUID | Required, foreign key to `partners.public_id` with restricted deletion |
| `member_id` | bigint | Required, foreign key to `members.id` with restricted deletion, inside the context |
| `customer_reference` | text | Required, 1 to 100 code points, unique per partner |
| `name` | text | Required, 1 to 100 code points |
| `inserted_at`, `updated_at` | UTC timestamps | Set on creation |

Values are trimmed, without NUL characters, and keep the case in which they
were entered. The migration that creates the table enrols every existing
member in the demo partner, with the member's public id as reference and the
name and email it was registered with, then removes `members.name`. Step 11.1
removes `enrolments.email`, which repeated the member's: a partner still gives
an email when it enrols a customer, to find or create the member, which keeps
it.

### Members invariants

| Rule | Application | Database |
| --- | --- | --- |
| An email belongs to one member, without regard to case | `MemberStore.link_member/1` inserts with `ON CONFLICT DO NOTHING` and reads the existing member | Unique index `members_lower_email_index` on `lower(email)` |
| A public id identifies one member | The application generates a UUID | Unique index on `public_id` |
| An enrolment has a customer reference and a name, and is made with an email | `Enrolment.enrolment_changeset/2` returns errors per field | `NOT NULL` columns, the email's in `members` |
| The reference and the name are 1 to 100 code points | `Enrolment.enrolment_changeset/2`, which counts code points as `char_length` does | `CHECK` constraints `enrolments_customer_reference_length` and `enrolments_name_length` |
| A customer reference names one customer of a partner | `enrol` returns `{:error, :customer_reference_taken}` | Unique index on `(partner_id, customer_reference)` |
| A partner enrols a member once | `enrol` returns `{:error, :already_enrolled}` | Unique index on `(partner_id, member_id)` |
| A partner reaches only its enrolments | `MemberStore` filters by `partner_id` | — |

Since step 10.3, an import changes the name of a customer already enrolled,
if it gives one, which must be valid as a new one; if it gives an email other
than the member's, its row fails. The reference and the emails never
change, and nothing deletes members or enrolments.

## Ledger context

Step 6.2 decided the ledger
([D24](DECISIONS.md#d24-keep-a-double-entry-ledger-with-a-balance-projected-on-each-account)),
from [the use cases](USE_CASES.md), and steps 6.5 and 6.6 the locking and the
idempotency key (D27, D28). The `Ledger.Wallet`, `Ledger.Program`,
`Ledger.Account`, `Ledger.Transaction`, `Ledger.Entry`, and
`Ledger.ReversalReason` schemas map its tables.

The diagram also defines the tables of the `Members` and `Partners` contexts,
which the ledger refers to by their public ids. `USERS` and `API_KEYS` are
defined in [the diagram of the Identity context](#identity-context).

```mermaid
erDiagram
  MEMBERS ||--|| WALLETS : "public_id, across contexts"
  PARTNERS ||--o{ PROGRAMS : "public_id, across contexts"
  PARTNERS ||--o{ ENROLMENTS : "public_id, across contexts"
  MEMBERS ||--o{ ENROLMENTS : "enrolled as"
  PROGRAMS ||--o{ ACCOUNTS : has
  WALLETS |o--o{ ACCOUNTS : "holds, unless a system account"
  ACCOUNTS ||--o{ ENTRIES : receives
  TRANSACTIONS ||--|{ ENTRIES : has
  TRANSACTIONS |o--o| TRANSACTIONS : reverses
  REVERSAL_REASONS |o--o{ TRANSACTIONS : "explains a reversal"
  USERS |o--o{ TRANSACTIONS : "records, across contexts"
  API_KEYS |o--o{ TRANSACTIONS : "records, across contexts"
  PARTNERS {
    bigint id PK
    uuid public_id UK
    text name UK "without regard to case"
    timestamp inserted_at
  }
  MEMBERS {
    bigint id PK
    uuid public_id UK
    text email UK "without regard to case"
    timestamp inserted_at
    timestamp updated_at
  }
  ENROLMENTS {
    bigint id PK
    uuid partner_id FK "unique with member_id"
    bigint member_id FK
    text customer_reference "unique per partner"
    text name
    timestamp inserted_at
    timestamp updated_at
  }
  WALLETS {
    bigint id PK
    uuid public_id UK
    uuid member_id FK, UK
    timestamp inserted_at
  }
  PROGRAMS {
    bigint id PK
    uuid public_id UK
    uuid partner_id FK
    text name
    text currency UK
    timestamp inserted_at
  }
  ACCOUNTS {
    bigint id PK
    uuid public_id UK
    bigint program_id FK
    text kind
    bigint wallet_id FK "member accounts only"
    bigint balance "member accounts only"
    timestamp inserted_at
    timestamp updated_at
  }
  TRANSACTIONS {
    bigint id PK
    uuid public_id UK
    text type
    text external_reference "nullable"
    text idempotency_key UK
    bytea request_fingerprint
    bigint reverses_id FK, UK "reversals only"
    text reason FK "reversals only"
    uuid acted_by_user_id FK "nullable"
    uuid acted_by_api_key_id FK "nullable"
    timestamp inserted_at
  }
  REVERSAL_REASONS {
    text code PK
    text name
    timestamp inserted_at
  }
  ENTRIES {
    bigint id PK
    bigint transaction_id FK
    bigint account_id FK
    bigint amount
    timestamp inserted_at
  }
```

### Wallet

The member's wallet: the container of the member's accounts, one per program.
A member has exactly one wallet.

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; never leaves the `Ledger` context |
| `public_id` | UUID | Required, unique, generated by the application; the identity used by the domain contract and the API |
| `member_id` | UUID | Required, unique, foreign key to the member's `public_id`, which cannot be deleted while the wallet exists; a context refers to another context's entity by its public id (D19) |
| `inserted_at` | UTC timestamp | Set on creation |

The wallet stores no balance: each of its accounts has its own. A wallet has no
accounts until the member's first earn in a program, which opens its account
in the same database transaction.

The `Ledger.Wallet` entity has an `accounts` association to its member
accounts, in the order of their id, loaded with their program, so a client
sees one balance per currency: a partner, only those of its own programs, and
an operator or the member, those of every program. A new wallet has `[]`. Since
step 6.13 the entity has no `balance` field, which was a virtual `0` until
then, and the API renders the accounts as `accounts` resources (D35).

### Ledger tables

| Table | Holds | Main rules |
| --- | --- | --- |
| `programs` | A partner's loyalty program and its currency | Name of 1 to 100 code points, trimmed; belongs to a partner by its public id; currency code unique on the platform (D45); the demo program belongs to the demo partner |
| `accounts` | A balance in one program's currency | Kind `member` with a wallet, or a system kind, `issuance`, `redemption`, or `expiration`, without one; one member account per wallet and program; one system account per program and kind; `balance` is zero or above in a member account and `NULL` in a system one |
| `transactions` | One business operation: `earn`, `redeem`, or `reversal` | Immutable; a transaction is reversed at most once; a reversal gives a reason from the catalog; a unique idempotency key with the request's fingerprint, kept forever (D28); since step 7.17, at most one of `acted_by_user_id` and `acted_by_api_key_id`, the public ids of who recorded it (D52) |
| `entries` | A signed amount moved into or out of one account | Immutable; non-zero; the entries of a transaction sum to zero per currency |
| `reversal_reasons` | The catalog of reasons a reversal can give, by code | Code of lowercase letters and underscores; added by migrations, never renamed or deleted (D32) |

An entry's currency is its account's program currency; entries store no
currency of their own. The demo program, `DEMO`, and its `issuance` and
`redemption` accounts are created by a migration; since step 7.6 another
migration gives it to the demo partner. `ProgramStore` creates a new program
with its `issuance` and `redemption` accounts in one transaction; nothing
creates an `expiration` account yet.

`Ledger.DoubleEntry` decides a transaction's entries. An earn moves points
from the program's issuance account to the member's, a redemption from the
member's account to the redemption one, and a reversal undoes each entry of
the original on the same account.

### Reversal reason

`Ledger.ReversalReason` is one row of the `reversal_reasons` catalog: a reason
a reversal can give (D32). A reversal stores its reason's code in
`transactions.reason`; earns and redemptions have none.

| Field | Type | Rules |
| --- | --- | --- |
| `code` | text | Primary key; 1 to 50 lowercase letters and underscores, starting with a letter; the value clients send and transactions store |
| `name` | text | Required, 1 to 100 characters; a description for people |
| `inserted_at` | UTC timestamp | Set on creation |

The migrations create the initial catalog:

| Code | Name | Typical use |
| --- | --- | --- |
| `refund` | The purchase was refunded | Reverse the earn of a returned purchase |
| `reward_not_delivered` | The reward was not delivered | Reverse a redemption whose reward failed |
| `correction` | A mistake of the partner or an operator | Undo a movement recorded by mistake |
| `fraud` | The movement was fraudulent | Undo a movement found to be fraud |
| `other` | Any other reason | Cases that no code covers yet |

Reasons are added by a migration that inserts a row, and are never renamed or
deleted: immutable transactions refer to their codes forever, and the foreign
key with restricted deletion protects them.

### Ledger invariants

| Rule | Application | Database |
| --- | --- | --- |
| A member has at most one wallet | `open_wallet` returns `{:error, :wallet_exists}` | Unique index on `member_id` |
| A public id identifies one wallet, program, account, or transaction | The application or the database generates a UUID | Unique index on `public_id` |
| A program's name is 1 to 100 code points | `Program.create_changeset/2` | Check `programs_name_length` |
| A currency code is 2 to 10 capital letters or digits, unique on the platform | `Program.create_changeset/2`; the store returns `currency_taken` | Check `programs_currency_format`, unique index |
| A program belongs to an existing partner | The caller's partner, from the API's scope | `partner_id` not null, foreign key to `partners.public_id` with restricted deletion |
| A partner's operation reaches only its programs | The stores filter by `programs.partner_id` (D45) | — |
| A member account has a wallet and a balance; a system account has neither | — | Checks `accounts_member_wallet` and `accounts_member_balance` |
| A member balance is never negative | The conditional debit of D27, since step 6.9 | Check `accounts_balance_not_negative` |
| One member account per wallet and program; one system account per program and kind | — | Partial unique indexes `accounts_member_program_index` and `accounts_system_kind_index` |
| A transaction's type is `earn`, `redeem`, or `reversal`; only a reversal refers to a reversed transaction | `Transaction.record_changeset/1` | Checks `transactions_type` and `transactions_reversal` |
| A transaction is reversed at most once | `LedgerStore` returns `already_reversed` | Unique index on `reverses_id` |
| Only an earn or a redemption is reversed, where the balance covers it | `LedgerStore` returns `not_reversible` or `insufficient_balance` | The balance, by check `accounts_balance_not_negative` |
| A reversal, and only a reversal, gives a reason from the catalog | `Transaction.record_changeset/1`; the store returns `unknown_reason` | Check `transactions_reason`, foreign key to `reversal_reasons` |
| An idempotency key is 1 to 255 printable ASCII characters and is used once, on the whole platform | `Transaction.record_changeset/1`; `LedgerStore` returns the recorded transaction to a retry of the same request, and `idempotency_key_reused` to another | Check `transactions_idempotency_key_format`, unique index |
| A request fingerprint is a SHA-256 hash | `RequestFields.fingerprint/1` computes it; `Transaction.record_changeset/1` checks its 32 bytes | Check `transactions_request_fingerprint_length`, on its 32 bytes |
| An external reference, if any, is 1 to 255 code points | `Transaction.record_changeset/1` | Check `transactions_external_reference_length` |
| A transaction is recorded by at most one user or API key, which exists; earlier ones by none | The use cases set the API's actor outside the fingerprint (D52) | Check `transactions_one_actor`, foreign keys to `users.public_id` and `api_keys.public_id` with restricted deletion |
| An entry's amount is a non-zero integer | `Entry.record_changeset/2` | Check `entries_amount_not_zero` |
| A transaction has entries, and they sum to zero per currency | `Transaction.record_changeset/1`, with each entry's currency | Deferred constraint triggers `transactions_balanced` and `entries_balanced`, checked at commit |
| Transactions and entries are never updated, deleted, or truncated | — | Triggers `transactions_immutable`, `entries_immutable`, and their `_not_truncated` triggers; only the migration of step 11.5 disabled them, to delete what the keys without a creator did (D29) |
| Entries are inserted only with their transaction, in the same database transaction | The store inserts them together | Triggers `transactions_noted` and `entries_with_new_transaction`, since step 6.15 |

A member account's `balance` is a projection: the adapter that records entries
updates it in the same database transaction, a debit applies only where the
balance covers it, and the reconciliation of D34 checks that it equals
the sum of the account's entries. A system account's `balance` is `NULL`; its
balance is the sum of its entries (D27).

Wallets cannot be edited or deleted yet.

### Movement request

`Ledger.MovementRequest` is not a table: it is the validated request of an
earn or a redemption, built in memory before the store records it (D30, D31).
Its key and fingerprint are stored in the transaction.

| Field | Type | Rules |
| --- | --- | --- |
| `type` | `:earn` or `:redeem` | Set by the use case |
| `wallet_id` | UUID | Required; the wallet's public id, compared in lowercase; an id that is not a UUID is reported as `wallet_not_found` |
| `currency` | text | Required; the program's currency code, without NUL characters |
| `amount` | integer | Required, greater than zero and at most 1,000,000,000 (D36) |
| `external_reference` | text | Optional, at most 255 code points, as the database's `char_length` counts, and without NUL characters; stored in the transaction |
| `idempotency_key` | text | Required, 1 to 255 printable ASCII characters; stored in the transaction |
| `request_fingerprint` | 32 bytes | Computed: SHA-256 of the type, the wallet, the currency, the amount, and the external reference, each prefixed by its byte size; stored in the transaction |
| `acted_by_user_id`, `acted_by_api_key_id` | UUID | Optional, at most one; who acts, set by the use case and outside the fingerprint (D52); stored in the transaction |

The fingerprint leaves the key out, so a retry with the same request matches,
and it includes the type, so an earn and a redemption with the same
parameters never do. Its encoding must not change: stored fingerprints are
compared with new ones forever.

### Reversal request

`Ledger.ReversalRequest` is the validated request of a reversal, also built in
memory (D32), with the same rules for `external_reference`,
`idempotency_key`, and the fingerprint's encoding, shared in
`Ledger.RequestFields`.

| Field | Type | Rules |
| --- | --- | --- |
| `transaction_id` | UUID | Required; the original transaction's public id, compared in lowercase; an id that is not a UUID is reported as `transaction_not_found` |
| `reason` | text | Required, without NUL characters; the code of a reversal reason, stored in the reversal |
| `external_reference` | text | Optional, at most 255 code points and without NUL characters |
| `idempotency_key` | text | Required, 1 to 255 printable ASCII characters |
| `request_fingerprint` | 32 bytes | Computed: SHA-256 of `reversal`, the transaction, the reason, and the external reference |
| `acted_by_user_id`, `acted_by_api_key_id` | UUID | Optional, at most one; who acts, set by the use case and outside the fingerprint (D52); stored in the reversal |

### Discrepancy

`Ledger.Discrepancy` is what the reconciliation reports, built in memory and
never stored (D34).

| Field | Type | Meaning |
| --- | --- | --- |
| `kind` | atom | `unbalanced_transaction` or `balance_mismatch` |
| `subject_id` | UUID | The public id of the transaction or the member account |
| `currency` | text | The program's currency of the entries compared |
| `expected` | integer | Zero for a transaction; the sum of the entries for an account |
| `actual` | integer | The sum of the entries for a transaction; the stored balance for an account |

## Identity context

Users sign in with magic links, and their tokens are stored as hashes (D42,
D44). Since step 7.6 a user can be the staff of one partner, and since step
9.3 a member, linked at sign-in (D67). `PARTNERS` and `MEMBERS` are defined in
[the diagram of the Ledger context](#ledger-context).

```mermaid
erDiagram
  PARTNERS |o--o{ USERS : "staffed by, across contexts"
  PARTNERS ||--o{ API_KEYS : "public_id, across contexts"
  USERS ||--o{ USERS_TOKENS : "signs in with"
  USERS ||--o{ USER_MEMBERS : "linked by"
  MEMBERS ||--o{ USER_MEMBERS : "public_id, across contexts"
  USERS |o--o{ API_KEYS : creates
  USERS |o--o{ API_KEYS : revokes
  USERS {
    bigint id PK
    uuid public_id UK
    text email UK "without regard to case"
    boolean operator
    uuid partner_id FK "nullable"
    timestamp last_signed_in_at "nullable"
    timestamp inserted_at
    timestamp updated_at
  }
  USER_MEMBERS {
    bigint id PK
    bigint user_id FK "unique with member_id"
    uuid member_id FK
    timestamp inserted_at
  }
  USERS_TOKENS {
    bigint id PK
    uuid public_id UK
    bigint user_id FK
    text context
    bytea token_hash "unique with context"
    text name "personal tokens only"
    text email "email verifications only"
    timestamp expires_at "personal tokens only"
    timestamp inserted_at
  }
  API_KEYS {
    bigint id PK
    uuid public_id UK
    uuid partner_id FK
    text lookup_id UK
    bytea secret_hash
    text name
    text_array allowed_ips
    timestamp last_used_at "nullable"
    timestamp revoked_at "nullable"
    uuid created_by_user_id FK
    uuid revoked_by_user_id FK "nullable"
    timestamp archived_at "nullable"
    timestamp inserted_at
  }
```

### User

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigint | Internal; never leaves the context |
| `public_id` | UUID | Unique; the `id` of the `users` resource |
| `email` | text | Required, trimmed, `local@domain.tld`, unique without regard to case (`users_lower_email_index`) |
| `operator` | boolean | `false` by default; gives the `operator` role |
| `partner_id` | UUID | Optional, foreign key to `partners.public_id` with restricted deletion; gives the `partner_user` role (D45) |
| `last_signed_in_at` | timestamp | Optional; set when a session starts, so an operator is `invited` until then (D64) |
| `inserted_at`, `updated_at` | timestamp | Microseconds, UTC |

### User member

Since step 9.3, in `user_members`, a user's link to a member of the `Members`
context, which gives the `member` role (D67). Signing in links the member of
the user's email; since step 9.4, verifying another email links its member
too, and a member may be linked to every user who verified its email.

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigint | Internal; orders a user's links |
| `user_id` | bigint | The user; deleting the user deletes their links |
| `member_id` | UUID | Foreign key to `members.public_id`, deleted with the member; unique with `user_id` |
| `inserted_at` | timestamp | When it was linked |

### User token

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigint | Internal |
| `public_id` | UUID | Unique; the `id` of a `personalTokens` resource |
| `user_id` | bigint | The user; deleting the user deletes their tokens |
| `context` | text | `sign_in_link`, `invitation` (since step 7.13, D51), `session`, `personal`, `demo_link` (since step 8.21, D65), or `email_verification` (since step 9.4, D67) (`users_tokens_context`); at most one `demo_link` per user (`users_tokens_one_demo_link`) |
| `token_hash` | bytea | SHA-256 of the secret; unique with `context` |
| `name` | text | Required for a personal token and absent otherwise (`users_tokens_personal_name`), at most 100 characters |
| `email` | text | The email an `email_verification` link was sent to (since step 9.4); required for that context and absent otherwise (`users_tokens_verification_email`, since step 9.7) |
| `expires_at` | timestamp | When a personal token stops authenticating (since step 11.4, D42); required for that context and absent otherwise (`users_tokens_personal_expiry`) |
| `inserted_at` | timestamp | When it was issued, from which the validity of the other tokens that expire counts |

### API key

A partner's key for its systems (D42, D47). Its secret is
`le_live_<lookup_id>_<random>`; the lookup id finds the key, and only the
hash of the whole secret is stored.

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigint | Internal |
| `public_id` | UUID | Unique; the `id` of an `apiKeys` resource |
| `partner_id` | UUID | Required, foreign key to `partners.public_id` with restricted deletion |
| `lookup_id` | text | Unique, 16 lower-case base32 characters |
| `secret_hash` | bytea | SHA-256 of the whole secret, compared in constant time |
| `name` | text | Required, 1 to 100 code points (`api_keys_name_length`) |
| `allowed_ips` | text[] | The IPv4 or IPv6 ranges, in canonical CIDR form, the key authenticates from; empty, the default, for any address; at most 20 (`api_keys_allowed_ips_count`), since step 11.3 (D47) |
| `last_used_at` | timestamp | Set each time the key authenticates a request |
| `revoked_at` | timestamp | Set once when revoked; a revoked key never authenticates |
| `created_by_user_id` | UUID | Required, the user who created it, foreign key to `users.public_id` (D52); since step 11.5, which deleted the keys made before step 7.17 without one |
| `revoked_by_user_id` | UUID | The user who revoked it, set with `revoked_at` and kept on a later revocation (D52) |
| `archived_at` | timestamp | Set when the partner deletes a revoked key for good, since step 8.17; only a revoked key (`archived_after_revoked`) |
| `inserted_at` | timestamp | When it was created |

### Identity invariants

- Secrets are never stored: only their hashes, and a secret is given once, in
  the email, the cookie, the answer that creates a personal token or an API
  key, or the output of the release task that makes a demo link.
- A partner lists and revokes only its own API keys; revoking keeps the key
  and the time of its first revocation.
- An API key with address ranges authenticates only from an address in one
  of them; only an active key's ranges change.
- An archived key, a revoked key the partner deleted for good, stays for the
  transactions that name it, and no list or revocation finds it again.
- A sign-in link token is valid for 15 minutes and works once: redeeming it
  deletes it with one `DELETE ... RETURNING`, so concurrent requests cannot
  both use it. An invitation, for 7 days (D51), and an email verification, for
  15 minutes (D67), work once too.
- A demo link has no expiry and works any number of times, while demo links are
  enabled and its user is an operator, until it is replaced or deleted (D65).
- A session is valid for 60 days after its sign-in; signing out deletes it.
  A personal token is valid until its `expires_at`, 24 hours after it is
  created or the days its user asked for, at most 30, unless configured
  otherwise, or until it is revoked (step 11.4).
- Expired tokens no longer authenticate, but stay in the table. Only those of
  email verifications are deleted, whenever a new one is issued.
- Revoking an operator deletes all their tokens (D64).

## Partners context

A partner is a company that runs loyalty programs on the platform (D42, D45).
`Partners.Partner` maps its table; programs and users refer to it by
`public_id`.

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigserial | Internal; never leaves the context |
| `public_id` | UUID | Unique; the identity other contexts store |
| `name` | text | Required, trimmed, 1 to 100 code points (`partners_name_length`), unique without regard to case (`partners_lower_name_index`) |
| `inserted_at` | UTC timestamp | Set on creation |

The migration that creates the table inserts the demo partner, with the fixed
public id that `Partners.demo_partner_id/0` returns. It owns the demo program
and is otherwise an ordinary partner: since step 11.14 no user acts for it
unless they are its user or an operator names it (D72).

## Audit context

`Audit.Entry` maps `audit.entries`, the append-only log of who did what, for
which partner, and when (D57). Its rows are snapshots: they keep public ids
and the actor's label without foreign keys, so the log outlives renames and
keeps the actor as it was. Having no relationships, it appears only in
[the complete model](#complete-model).

| Field | Type | Rules |
| --- | --- | --- |
| `id` | bigserial | Internal; orders the log |
| `public_id` | UUID | Unique |
| `action` | varchar | `member_enrolled`, `member_renamed`, `points_earned`, `points_redeemed`, `transaction_reversed`, `partner_onboarded`, `api_key_created`, `api_key_revoked`, `api_key_archived`, `api_key_allowed_ips_set`, `operator_invited`, `operator_revoked`, `signed_in_with_demo_link`, `personal_token_created`, `personal_token_revoked`, `user_invited`, `webhook_endpoint_set`, `webhook_secret_rotated`, `webhook_event_redelivered`, or `import_created` |
| `actor_type` | varchar | `user`, `api_key`, or, since step 11.27, `system`, for a job or a task that `Audit.Actor` declares |
| `actor_id` | UUID | The actor's public id, or a system actor's fixed id |
| `actor_label` | varchar | The user's email or the key's name when it acted, or the system actor's name, `seed` or `release` |
| `partner_id` | UUID, nullable | The partner acted for or, when one is onboarded, the new one; `NULL` for an action of no partner |
| `subject_type` | varchar | `member`, `transaction`, `partner`, `api_key`, `personal_token`, `user`, `webhook_endpoint`, `webhook_event`, or `import` |
| `subject_id` | UUID | The subject's public id; a new id each time for an action that repeats on one subject: setting, rotating, or redelivering a webhook, inviting or revoking an operator, signing in with a demo link (step 8.16), and renaming a member (step 11.27) |
| `details` | JSON map, default `{}` | What the action changed, as it was then (D58) |
| `inserted_at` | UTC timestamp | When the action occurred |

| Rule | Application | Database |
| --- | --- | --- |
| The log is append-only | `EntryStore` only inserts | The statement trigger `entries_append_only` rejects `UPDATE`, `DELETE`, and `TRUNCATE` |
| A change and its entry are stored together or not at all | `RecordAction` runs both in one transaction | Transaction atomicity |
| An action on a `subject_id` for a partner is recorded once | `insert_entry/1` uses `ON CONFLICT DO NOTHING` | `entries_once_index` on `(action, subject_id, partner_id)` with `NULLS NOT DISTINCT` |
| A partner's entries list quickly | `list_entries/2` filters by partner, newest first | Index on `(partner_id, id)` |

## Webhooks context

Decided by
[D62](DECISIONS.md#d62-notify-partners-of-movements-with-signed-webhooks-delivered-by-oban)
and stored since step 8.2. Oban's own `oban.oban_jobs` table holds the pending
deliveries and `oban.oban_peers` elects its leader. Finished jobs are pruned seven
days after they ran or, if completed, were scheduled, while events and attempts
stay. The diagram leaves Oban's tables out.

```mermaid
erDiagram
  PARTNERS ||--o| ENDPOINTS : "public_id, across contexts"
  PARTNERS ||--o{ EVENTS : "public_id, across contexts"
  TRANSACTIONS |o--o| EVENTS : "public_id, across contexts"
  IMPORTS |o--o| EVENTS : "public_id, across contexts"
  EVENTS ||--o{ ATTEMPTS : "delivered by"
  ENDPOINTS {
    bigint id PK
    uuid partner_id FK, UK
    text url
    bytea secret "encrypted"
    boolean enabled
    timestamp inserted_at
    timestamp updated_at
  }
  EVENTS {
    bigint id PK
    text public_id UK
    uuid partner_id FK
    uuid transaction_id FK, UK "movements only"
    uuid import_id FK, UK "imports only"
    text type
    bytea payload
    text status
    timestamp inserted_at
    timestamp updated_at
  }
  ATTEMPTS {
    bigint id PK
    bigint event_id FK
    integer number "unique with event_id"
    text url
    integer status_code "nullable"
    text error "nullable"
    integer duration_ms
    timestamp inserted_at
  }
```

### Webhook endpoint

| Field | Type | Notes |
| --- | --- | --- |
| `id` | bigserial | Internal primary key |
| `partner_id` | reference | Unique: at most one endpoint per partner; created at the demo receiver when the partner is registered (step 8.7) |
| `url` | string | An `https` URL, at most 2,048 characters, or plain http to `localhost` or `127.0.0.1` outside production; the constraint `url_is_https_or_local` checks it in part, and allows local http with a port in any environment; the demo receiver's URL keeps the share of deliveries it fails in its query, as `?fail=503&rate=30` (step 8.25, D66) |
| `secret` | encrypted binary | `whsec_` and 32 random bytes in Base64, encrypted with AES-256-GCM; the first is never shown, and rotating it shows the new one once |
| `enabled` | boolean | A disabled endpoint records no new events; those already recorded are still delivered |
| `inserted_at`, `updated_at` | timestamps | |

### Webhook event

| Field | Type | Notes |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; its attempts refer to it |
| `public_id` | string | `evt_` and a UUID, sent as `webhook-id` in every attempt |
| `partner_id` | reference | The partner notified |
| `transaction_id` | reference, nullable | The movement notified; unique: one event per movement |
| `import_id` | reference, nullable | The import notified, since step 10.6; unique: one event per import |
| `type` | string | `transaction.earned`, `transaction.redeemed`, `transaction.reversed`, or `import.completed` |
| `payload` | binary | The JSON body, built once and sent unchanged |
| `status` | string | `pending`, `delivered`, or `failed` |
| `inserted_at`, `updated_at` | timestamps | |

### Webhook attempt

| Field | Type | Notes |
| --- | --- | --- |
| `id` | bigserial | Internal primary key |
| `event_id` | reference | The event attempted |
| `number` | integer | From 1, after the event's previous attempts; unique with the event |
| `url` | string | The endpoint's URL at the attempt |
| `status_code` | integer or null | The response's status, null without a response |
| `error` | string or null | The timeout or connection error; exactly one of the status and the error is set |
| `duration_ms` | integer | |
| `inserted_at` | timestamp | Append-only: never updated or deleted |

### Webhooks invariants

- A committed movement of a partner with an enabled endpoint has exactly one
  event, inserted with its first Oban job in its transaction; a rolled-back movement
  has neither, and an import's has none.
- An import that ends while its partner's endpoint is enabled has exactly one
  event, inserted in the transaction that completes it.
- An event has an import when its type is `import.completed`, and otherwise a
  transaction, never both: the constraint `subject_is_of_type` checks it.
- An event is `delivered` once an attempt got a `2xx`, whatever others do, and
  `failed` after the last of its job's 8 attempts failed. Only a failed event
  can be redelivered, which sets it back to `pending` with a new job.
- Every attempt of an event signs the same payload with its own timestamp, and
  uses the URL and the secret the endpoint has then.
- A statement trigger rejects any update, delete, or truncate of
  `webhooks.attempts`.
- Endpoints and events reference their partner, and events their
  transaction or import, by public id, with `ON DELETE RESTRICT`.

## Imports context

Decided by
[D68](DECISIONS.md#d68-import-a-partners-file-with-one-broadway-pipeline-over-postgresql)
and stored since step 10.2. The uploaded file itself is not kept.

```mermaid
erDiagram
  PARTNERS ||--o{ IMPORTS : "public_id, across contexts"
  USERS |o--o{ IMPORTS : "uploads, across contexts"
  API_KEYS |o--o{ IMPORTS : "uploads, across contexts"
  IMPORTS ||--|{ ROWS : has
  TRANSACTIONS |o--o{ ROWS : "public_id, across contexts"
  IMPORTS {
    bigint id PK
    uuid public_id UK
    uuid partner_id FK
    text status
    integer total_rows
    integer applied_rows
    integer failed_rows
    uuid acted_by_user_id FK "nullable"
    uuid acted_by_api_key_id FK "nullable"
    varchar actor_label
    timestamp inserted_at
    timestamp updated_at
  }
  ROWS {
    bigint id PK
    bigint import_id FK "unique with line"
    integer line
    text record
    text customer_reference
    jsonb data
    text status
    text reason "failed rows only"
    uuid transaction_id FK "applied operations only"
  }
```

### Import

| Field | Type | Notes |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; its rows refer to it |
| `public_id` | UUID | Unique |
| `partner_id` | reference | The partner whose file it is |
| `status` | string | `processing` or `completed` |
| `total_rows` | integer | The file's customers and operations |
| `applied_rows`, `failed_rows` | integers | How many of them are applied and how many failed, since step 10.12 |
| `acted_by_user_id`, `acted_by_api_key_id` | references, nullable | Who uploaded it (D52) |
| `actor_label` | string | Since step 11.27, the user's email or the key's name when it uploaded the file, so the members it enrols or renames are recorded with it in the audit log (D57) |
| `inserted_at`, `updated_at` | timestamps | |

### Import row

| Field | Type | Notes |
| --- | --- | --- |
| `id` | bigserial | Internal primary key; the pending rows are read in its order |
| `import_id` | reference | Its import |
| `line` | integer | Its line of the file, from 1; unique with the import |
| `record` | string | `customer` or `operation` |
| `customer_reference` | string | Trimmed, as an enrolment's |
| `data` | JSON map | The record's other fields: a customer's `name` and `email`, or an operation's `operation_id`, of 1 to 200 printable ASCII characters, `type`, `earn` or `redeem`, `currency`, `amount`, an integer, and `external_reference`; the name, the email, and the external reference may be null |
| `status` | string | `pending`, `applied`, or `failed` |
| `reason` | string, nullable | Why it failed: `email_mismatch`, `already_enrolled`, `unknown_customer`, `program_not_found`, `idempotency_key_reused`, `insufficient_balance`, `internal_error`, or an invalid field and its error, such as `email_required` |
| `transaction_id` | reference, nullable | The transaction of an applied operation, by its public id; the same operation imported again has that of the first time |

A partial index on the pending rows, since step 10.3, finds the next ones of
every import in order, and since step 10.4 another finds the imports with
pending customers, whose operations wait. A row goes from `pending` to `applied`
or `failed` once.

An import counts its rows as they go from `pending` to `applied` or `failed`,
in the same transaction. Its pending rows are the rest of its total.

An operation's idempotency key is `import:<partner id>:<operation_id>`, so
importing it again returns its first transaction and moves nothing, and another
operation with the same id fails with `idempotency_key_reused`.

### Imports invariants

| Rule | Application | Database |
| --- | --- | --- |
| An import and all its rows are stored together or not at all | `ImportStore` inserts them in one transaction | Transaction atomicity |
| An import has one actor | `Import.new/3` takes it | Check `imports_one_actor` |
| A row has a reason exactly when it failed | A new row is pending, without one | Check `rows_reason_when_failed` |
| An applied operation, and no other row, has its transaction | `ApplyOperation` returns it | Check `rows_transaction_when_applied` |
| An import is completed when none of its rows is pending | `ImportStore` completes it as it settles them, with the import locked | |
| An import counts each row that settles once | `ImportStore` counts only those that were pending, as it settles them | Check `imports_settled_rows_within_total`, that the counts are not negative nor above the total |
| A file has 1 to `IMPORT_MAX_LINES` rows, 50,000 by default, customers before operations, at most `IMPORT_MAX_BYTES`, 10,000,000 by default (D70), and 10,000 per record; a blank line counts in `line` but is no row | `ImportFile` rejects the whole file | Check `imports_total_rows_positive` |
| An import belongs to an existing partner and actor | The request's, from the API's scope | Foreign keys with restricted deletion |

## Across contexts

- A wallet refers to its member by the member's `public_id`, never by the
  internal `id`, which does not leave `Members` (D19). The database keeps a
  foreign key on `public_id`, with restricted deletion.
- Enrolling a customer links or creates the member, opens the wallet of a new
  member, and stores the enrolment together, or none: the `EnrolMember` use
  case runs them in one transaction.

| Rule | Application | Database |
| --- | --- | --- |
| A member, its wallet, and its first enrolment are created together or not at all | `EnrolMember` runs the inserts in one transaction | Transaction atomicity |
| A wallet belongs to an existing member | `enrol` creates both | Foreign key with restricted deletion |
| An enrolment belongs to an existing partner | The caller's partner, from the API's scope; `enrol` answers `partner_not_found` | Foreign key to `partners.public_id` with restricted deletion |
| A program belongs to an existing partner, and so does a user who has one | `Partners.onboard/3` creates a partner, its first program, and optionally its first user in one transaction; `Identity.register_user/1` answers `partner_not_found` | Foreign keys to `partners.public_id` with restricted deletion; only `programs.partner_id` is required |
| A partner has a webhook endpoint from its registration | `RegisterPartner` creates it through the `RegistrationNotifier` port, in the same transaction | Unique index on `webhooks.endpoints.partner_id`, for at most one |
