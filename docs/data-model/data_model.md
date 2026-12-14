# Data model, sheet by sheet

The printable data model of the database after the migrations of section 11,
read from a migrated database. It follows the four sheets of the diagram,
drawn in [`data_model.drawio`](data_model.drawio), and its A4 print,
[`data_model.pdf`](data_model.pdf), has this order:

- this introduction;
- the diagram, one page per sheet;
- the tables, one page per sheet: what each holds and how it works, with the
  comments;
- the columns and indexes, two pages per sheet: each table's columns,
  indexes, and the rules the database enforces.

The living description of the model, with its invariants and where each one
is enforced, is [`DATA_MODEL.md`](../DATA_MODEL.md).

## How to read it

The diagram's arrows point to the table that holds the foreign key: solid
within a context, dashed across contexts. Each frame is a context, and its
tables live in the PostgreSQL schema of its name (D69). Each box is named
after its Ecto schema.

The comments under each table are of three kinds:

- **Review**: something that may cause problems and deserves a decision.
- **Note**: a limitation or a detail worth knowing.
- **Resolved**: a comment of the first review that a step of section 11
  resolved, kept with the step that did it.

In the tables of columns:

- **Type**: the PostgreSQL type. Every `timestamp` is UTC, with microseconds.
- **Null**: "yes" when the column can be empty.
- **Key**: **PK** primary key, **FK** foreign key and where it points, **UK**
  unique on its own. A foreign key restricts the deletion of the row it points
  to, unless it says "cascade".
- **Indexes**: "unique" also prevents duplicates; "partial" covers only the
  rows of its condition. Every unique index on `public_id` finds a row by its
  public id, and every `_pkey` is the primary key's.
- **Rules**: `CHECK` constraints, unless they say "Trigger".

Every `id` is a `bigint` that the database numbers on its own. Oban's tables,
in the `oban` schema, and Ecto's `public.schema_migrations` belong to their
libraries and are not described here.

## What matters most

All five are still open.

| Priority | What | Where |
| --- | --- | --- |
| 1 | The idempotency key is unique on the whole platform, and D28 asked for it to be unique per partner | Sheet 3, `ledger.transactions` |
| 2 | Personal data cannot be deleted, and two tables keep it with no time limit and without needing it to operate | Sheet 1, `audit.entries`; sheet 4, `imports.rows` |
| 3 | The points summary adds up every entry of the platform on each query | Sheet 3, `ledger.entries` |
| 4 | Rotating the webhook secret invalidates the previous one at once | Sheet 4, `webhooks.endpoints` |
| 5 | A user can be an operator and belong to a partner at the same time, and the database does not prevent it | Sheet 2, `identity.users` |

## What is very good

- **The money is protected twice.** The application validates and the
  database checks again. A bug in the code cannot unbalance the ledger or
  leave a negative balance.
- **The contexts are separate.** Each keeps its tables in its own schema, and
  they almost always refer to each other by the public id: the internal ids
  do not leave their context.
- **Secrets are not stored.** Only their hashes, except the webhook's, which
  is encrypted.

## What section 11 changed

- **11.1** removed the enrolment's email, which repeated its member's.
- **11.2** renamed `MemberLink` to `UserMember`, after its table.
- **11.3** gave each API key an optional allowlist of address ranges.
- **11.4** made personal tokens expire.
- **11.5** made an API key's creator required.
- **11.10** moved each table to the schema of its context and dropped the
  prefixes that repeated it: `audit_entries` is now `audit.entries`,
  `import_rows` is `imports.rows`, and `webhook_events` is `webhooks.events`.
  Indexes, constraints, and triggers lost the prefix too.
- **11.14** stopped treating the demo partner as special: it is an ordinary
  row of `partners.partners`.

## The tables, sheet by sheet

What each table holds and how it works, with the comments.

### Sheet 1. Partners, Audit, and Members

#### `partners.partners` (Partner)

A company that runs points programs on the platform. It only holds its name,
unique without regard to case. It is the root of the model: its programs,
users, customers, API keys, webhook, and imports all hang from it.

- **Note.** A partner cannot be deactivated or renamed. If one leaves, its
  keys must be revoked and its users' access removed separately.

#### `audit.entries` (Audit.Entry)

The record of who did what, for which partner, and when. It only accepts
inserts: a trigger rejects any change or deletion. Each row is a snapshot: it
copies the ids and the actor's name or email at that moment, without foreign
keys. That is why it has no arrows in the diagram.

- **Review.** It keeps emails forever, in `actor_label` and in `details`. If
  someone asks for their data to be deleted, the trigger prevents it. Decide
  on a retention period, or store only the ids.
- **Note.** An import records `import_created` when its file is accepted, and
  each customer it enrols or renames and each operation it applies records
  its own entry, as the import's actor (D74).
- **Note.** `actor_label` takes 255 characters, but a user's email has no
  limit. With a longer one, the whole audited action would fail.

#### `members.members` (Member)

A person who takes part in the programs, unique on the whole platform. It
only holds their email: the first one a partner enrolled them with. If
another partner enrols that email, the same row is reused.

- **Note.** `updated_at` never changes, because nothing updates this table.

#### `members.enrolments` (Enrolment)

A partner's customer: it links a partner to a member and holds what that
partner knows about them, their customer reference and name. A partner sees
members only through its enrolments.

- **Note.** Only the name can be changed, and only by an import. If a
  customer changes their email, there is no way to correct it today: an
  import that names another email fails with `email_mismatch`.
- **Resolved (11.1).** The enrolment no longer keeps its own email, which
  repeated its member's; it reads the member's.

### Sheet 2. Identity

#### `identity.users` (User)

A person who signs in, identified by their email. Their roles are not in one
column: they are an operator if `operator` is true, a partner user if they
have a `partner_id`, and a member if `user_members` links them to one.

- **Review.** Nothing prevents a user from being an operator and belonging to
  a partner at the same time. Inviting an operator avoids it, but the console
  task `create_user` does not. A `CHECK` constraint would close it.

#### `identity.users_tokens` (UserToken)

The users' links, sessions, and personal tokens. It stores the hash, never
the secret. `context` says what each one is for. The validities below are the
defaults; each one is configurable (D70).

| Context | Purpose | Expires |
| --- | --- | --- |
| `sign_in_link` | Sign in with an emailed link | 15 minutes, one use |
| `invitation` | First sign-in of an invited user | 7 days, one use |
| `email_verification` | Verify another email | 15 minutes, one use |
| `session` | Web session | 60 days |
| `personal` | Token for the user's own tools | 24 hours, or as the user asks, up to 30 days; or when revoked |
| `demo_link` | Enter the demo as an operator | Never, until deleted |

- **Note.** Expired links, sessions, and personal tokens are not deleted,
  except email verifications. The table keeps growing; a periodic job would
  be enough, and Oban is already installed.
- **Resolved (11.4).** Personal tokens no longer last until revoked: they
  expire at `expires_at`.

#### `identity.user_members` (UserMember)

Links a user to the members they are. It is created at sign-in, if their
email is a member's, or when they verify another email. A user can be
several members, and a member can be linked to several users.

- **Note.** A link cannot be undone. If someone loses control of an email,
  their user still sees that member's wallets.
- **Resolved (11.2).** The schema was called `MemberLink`; it is now named
  after its table.

#### `identity.api_keys` (ApiKey)

The keys a partner's systems call the API with. `lookup_id` finds the key and
`secret_hash` checks it. A key with address ranges authenticates only from
them. It records who created it and who revoked it. A revoked key can be
archived: it disappears from the lists, but is kept because transactions name
it.

- **Note.** `last_used_at` is written on every authenticated request. With
  heavy traffic on one key, every request updates the same row. Updating it
  at most once a minute would be enough.
- **Note.** Keys do not expire. Address ranges limit where a stolen key
  works, but not for how long.
- **Note.** The client's address comes from Fly.io's `Fly-Client-IP` header,
  which a client cannot forge through Fly's proxy (D47).
- **Resolved (11.5).** `created_by_user_id` could be null, in keys made
  before step 7.17. Those keys were deleted, with what they recorded, and the
  column is required.

### Sheet 3. Ledger

Double-entry bookkeeping: each operation is a transaction whose entries sum
to zero. Points do not appear or disappear; they move between accounts. An
earn moves them from the program's `issuance` account to the member's, a
redemption from the member's to `redemption`, and a reversal undoes the
original entries.

#### `ledger.programs` (Program)

A partner's points program and its currency, such as `DEMO`.

- **Note.** A currency code is unique on the whole platform, so partners
  compete for codes. D45 already accepted this cost.

#### `ledger.wallets` (Wallet)

A member's wallet: each has exactly one, opened when the member is created.
It holds no balance; it only groups their accounts.

#### `ledger.accounts` (Account)

A balance in a program's currency. **Member** accounts have a wallet and a
balance that is never negative; they open on the first movement in the
program. **System** accounts, `issuance` and `redemption`, are two per
program, with no wallet and no stored balance: theirs is the sum of their
entries.

- **Note.** The balance is a copy of the sum of the entries, for fast reads.
  Reconciliation detects any difference, but only when an operator runs it.
- **Note.** The `expiration` kind is reserved for section 13, which expires
  points; none exists yet.

#### `ledger.reversal_reasons` (ReversalReason)

The catalog of reasons for a reversal: `refund`, `reward_not_delivered`,
`correction`, `fraud`, and `other`. Migrations add to it, and it is never
renamed or deleted, because transactions use it.

#### `ledger.transactions` (Transaction)

A business operation: earn, redeem, or reverse. It cannot be changed or
deleted; a mistake is corrected with a reversal, at most one per
transaction. It records who did it and its idempotency key, so a retry is
not applied twice.

- **Review.** `idempotency_key` is unique on the whole platform. D28 said
  section 7 would make it unique per partner, and that was not done. If two
  partners use the same key, the second gets `idempotency_key_reused`. Worse,
  imports use `import:<partner>:<operation>`, so a partner that knows
  another's id could take its keys through the API. The fix is to store the
  partner in the transaction, with a unique index on partner and key.
- **Note.** It does not store its partner, which takes three joins to find.
  The same fix solves this.
- **Note.** Reversals are total. If the member already spent the points,
  reversing the earn fails with `insufficient_balance`.

#### `ledger.entries` (Ledger.Entry)

Each row adds points to an account or takes them away. At commit, the
database checks that each transaction's entries sum to zero, and it never
lets them be changed or added to afterwards.

- **Review.** A partner's points summary adds up the entries of **all**
  partners and then keeps its own. With millions of entries the dashboard
  will be slow. Filtering before adding is a small change.

### Sheet 4. Imports and Webhooks

#### `imports.imports` (Import)

A file of customers and operations that a partner uploads. It goes from
`processing` to `completed` when all its rows are settled, and counts how
many were applied and how many failed.

- **Note.** `completed` does not mean that all went well: an import whose
  rows all failed is completed too. Look at `failed_rows`.
- **Note.** It does not store the file's name, which would help to recognise
  it in the list.

#### `imports.rows` (Row)

Each line of the file: a customer or an operation. It starts `pending` and
ends `applied`, or `failed` with its reason. An applied operation points to
its transaction. Operations wait until all the customers are settled.

- **Review.** `data` keeps each customer's name and email forever, even when
  `members.enrolments` and `members.members` already have them. A file has up
  to 50,000 lines by default. Empty it or delete it some time after the
  import ends.
- **Note.** It has no dates: there is no way to tell when each row was
  applied.

#### `webhooks.endpoints` (Endpoint)

The URL where a partner is notified, at most one, and the secret that signs
the notifications. The secret is encrypted rather than hashed, because it is
needed to sign.

- **Review.** Rotating the secret replaces the previous one at once. Until
  the partner changes it in its system, it will reject the notifications;
  retries make up for it for about 28 hours. The usual practice is to accept
  both for a while.
- **Note.** Disabling it only stops new notifications. Those already pending
  are still sent.
- **Note.** A URL whose host resolves to a private, loopback, link-local, or
  reserved address is refused, when it is set and again at each delivery
  (D62). The application checks it; the database only checks the scheme.

#### `webhooks.events` (Event)

Each notification to a partner: of a movement or of the end of an import,
never both. It is stored in the same transaction that causes it, so none is
lost. `payload` is the exact message, and every attempt sends the same one.

- **Note.** An import's movements are not notified one by one; only the
  import is, when it ends.

#### `webhooks.attempts` (Attempt)

Each attempt to deliver a notification, with the response or the error: up
to eight per delivery, over about 28 hours. It only accepts inserts, like the
audit log.

- **Note.** Neither events nor attempts are ever deleted, and the trigger
  prevents cleaning the attempts up. This is the table that will grow most if
  a partner's server fails often.

## The columns and indexes, sheet by sheet

For each table, its columns, its indexes, and the rules the database
enforces.

### Sheet 1. Partners, Audit, and Members: columns

#### Columns of `partners.partners` (Partner)

A company that runs programs on the platform.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; never leaves the context |
| `public_id` | uuid | no | UK | Public identity, generated by the application; every other context refers to the partner by it |
| `name` | text | no | UK | Trimmed, 1 to 100 code points |
| `inserted_at` | timestamp | no | — | When the row was created |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `partners_pkey` | `id` | unique | Primary key |
| `partners_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `partners_lower_name_index` | `lower(name)` | unique | One partner per name, without regard to case |

| Rule | What it enforces |
| --- | --- |
| `partners_name_length` | `name` has 1 to 100 code points |

#### Columns of `audit.entries` (Audit.Entry)

The append-only log of who did what. No foreign keys: its ids are copies.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; orders the log |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `action` | varchar(255) | no | — | One of 20 actions, such as `points_earned` or `api_key_allowed_ips_set` |
| `actor_type` | varchar(255) | no | — | `user`, `api_key`, or `system` |
| `actor_id` | uuid | no | — | The actor's public id, or a system actor's fixed id |
| `actor_label` | varchar(255) | no | — | The user's email or the key's name, as it was then, or the system actor's name |
| `partner_id` | uuid | yes | — | The partner acted for; null for an action of no partner |
| `subject_type` | varchar(255) | no | — | One of 9 types, such as `member` or `transaction` |
| `subject_id` | uuid | no | — | The subject's public id, or a new id for an action that repeats on one subject |
| `details` | jsonb | no | — | What the action changed, as it was then. Default `{}` |
| `inserted_at` | timestamp | no | — | When the action occurred |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `entries_pkey` | `id` | unique | Primary key |
| `entries_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `entries_once_index` | `action, subject_id, partner_id` | unique | Records an action once per subject and partner; two null partners count as equal |
| `entries_partner_id_id_index` | `partner_id, id` | plain | Lists a partner's entries, newest first |

| Rule | What it enforces |
| --- | --- |
| `entries_append_only` | Trigger: rejects `UPDATE`, `DELETE`, and `TRUNCATE` |

#### Columns of `members.members` (Member)

A person, unique on the whole platform.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; never leaves the context |
| `public_id` | uuid | no | UK | Public identity, generated by the application; wallets and user links refer to it |
| `email` | text | no | UK | The first enrolment's email; every enrolment of the member reads it |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | Never changes today |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `members_pkey` | `id` | unique | Primary key |
| `members_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `members_lower_email_index` | `lower(email)` | unique | One member per email, without regard to case; finds the member of an email |

#### Columns of `members.enrolments` (Enrolment)

A partner's customer, linked to a member.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; orders a partner's customers |
| `partner_id` | uuid | no | FK `partners.partners.public_id` | The partner that enrolled the customer |
| `member_id` | bigint | no | FK `members.members.id` | The member; by internal id, as both tables are in one context |
| `customer_reference` | text | no | — | The partner's own id for the customer; trimmed, 1 to 100 code points |
| `name` | text | no | — | Trimmed, 1 to 100 code points; an import can change it |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | When the row last changed |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `enrolments_pkey` | `id` | unique | Primary key |
| `enrolments_member_id_index` | `member_id` | plain | Finds a member's enrolments |
| `enrolments_partner_id_customer_reference_index` | `partner_id, customer_reference` | unique | A reference names one customer of a partner; finds it |
| `enrolments_partner_id_member_id_index` | `partner_id, member_id` | unique | A partner enrols a member once |

| Rule | What it enforces |
| --- | --- |
| `enrolments_customer_reference_length` | `customer_reference` has 1 to 100 code points |
| `enrolments_name_length` | `name` has 1 to 100 code points |

### Sheet 2. Identity: columns

#### Columns of `identity.users` (User)

A person who signs in.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; never leaves the context |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `email` | text | no | UK | Trimmed, `local@domain.tld` |
| `operator` | boolean | no | — | Gives the operator role. Default `false` |
| `partner_id` | uuid | yes | FK `partners.partners.public_id` | Gives the partner user role; null for a user of no partner |
| `last_signed_in_at` | timestamp | yes | — | Null until the first sign-in |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | When the row last changed |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `users_pkey` | `id` | unique | Primary key |
| `users_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `users_lower_email_index` | `lower(email)` | unique | One user per email, without regard to case; finds the user at sign-in |
| `users_partner_id_index` | `partner_id` | plain | Lists a partner's users |

#### Columns of `identity.users_tokens` (UserToken)

The users' links, sessions, and personal tokens.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `user_id` | bigint | no | FK `identity.users.id` cascade | The user; deleting the user deletes their tokens |
| `context` | text | no | — | `sign_in_link`, `invitation`, `session`, `personal`, `demo_link`, or `email_verification` |
| `token_hash` | bytea | no | — | SHA-256 of the secret, 32 bytes; the secret is never stored |
| `name` | text | yes | — | Only a personal token has one; at most 100 code points |
| `email` | text | yes | — | Only an email verification has one: the email to verify |
| `expires_at` | timestamp | yes | — | Only a personal token has one: when it stops authenticating |
| `inserted_at` | timestamp | no | — | When it was issued; the other contexts' validity counts from here |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `users_tokens_pkey` | `id` | unique | Primary key |
| `users_tokens_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `users_tokens_context_token_hash_index` | `context, token_hash` | unique | Finds a token by its purpose and secret |
| `users_tokens_one_demo_link` | `user_id` where `context = 'demo_link'` | unique, partial | At most one demo link per user |
| `users_tokens_user_id_index` | `user_id` | plain | Finds a user's tokens |

| Rule | What it enforces |
| --- | --- |
| `users_tokens_context` | `context` is one of the six values |
| `users_tokens_personal_name` | `name` is present exactly for `personal` |
| `users_tokens_personal_expiry` | `expires_at` is present exactly for `personal` |
| `users_tokens_verification_email` | `email` is present exactly for `email_verification` |

#### Columns of `identity.user_members` (UserMember)

A link between a user and a member they are.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; orders a user's links |
| `user_id` | bigint | no | FK `identity.users.id` cascade | The user; deleting the user deletes the link |
| `member_id` | uuid | no | FK `members.members.public_id` cascade | The member, by public id; deleting the member deletes the link |
| `inserted_at` | timestamp | no | — | When they were linked |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `user_members_pkey` | `id` | unique | Primary key |
| `user_members_member_id_index` | `member_id` | plain | Finds a member's links |
| `user_members_user_id_index` | `user_id` | plain | Finds a user's links; redundant, as the unique index starts with `user_id` |
| `user_members_user_id_member_id_index` | `user_id, member_id` | unique | A user is linked to a member once |

#### Columns of `identity.api_keys` (ApiKey)

A key of a partner's systems.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `partner_id` | uuid | no | FK `partners.partners.public_id` | The partner the key acts as |
| `lookup_id` | text | no | UK | 16 base32 characters of the secret, which find the key |
| `secret_hash` | bytea | no | — | SHA-256 of the whole secret, 32 bytes |
| `name` | text | no | — | Trimmed, 1 to 100 code points |
| `allowed_ips` | text[] | no | — | IPv4 or IPv6 CIDR ranges the key authenticates from, at most 20; empty allows any address. Default empty |
| `last_used_at` | timestamp | yes | — | Set on each authenticated request |
| `revoked_at` | timestamp | yes | — | Set once; a revoked key never authenticates |
| `archived_at` | timestamp | yes | — | Set when the partner deletes a revoked key for good |
| `created_by_user_id` | uuid | no | FK `identity.users.public_id` | Who created it |
| `revoked_by_user_id` | uuid | yes | FK `identity.users.public_id` | Who revoked it |
| `inserted_at` | timestamp | no | — | When the row was created |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `api_keys_pkey` | `id` | unique | Primary key |
| `api_keys_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `api_keys_lookup_id_index` | `lookup_id` | unique | Finds the key of a request |
| `api_keys_partner_id_index` | `partner_id` | plain | Lists a partner's keys |

| Rule | What it enforces |
| --- | --- |
| `api_keys_name_length` | `name` has 1 to 100 code points |
| `api_keys_allowed_ips_count` | `allowed_ips` has at most 20 ranges |
| `archived_after_revoked` | Only a revoked key is archived |

### Sheet 3. Ledger: columns

#### Columns of `ledger.programs` (Program)

A partner's points program and its currency.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `partner_id` | uuid | no | FK `partners.partners.public_id` | The partner that owns the program |
| `name` | text | no | — | Trimmed, 1 to 100 code points |
| `currency` | text | no | UK | 2 to 10 capital letters or digits, such as `DEMO` |
| `inserted_at` | timestamp | no | — | When the row was created |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `programs_pkey` | `id` | unique | Primary key |
| `programs_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `programs_currency_index` | `currency` | unique | One program per currency on the platform; finds it |
| `programs_partner_id_index` | `partner_id` | plain | Lists a partner's programs |

| Rule | What it enforces |
| --- | --- |
| `programs_name_length` | `name` has 1 to 100 code points |
| `programs_currency_format` | `currency` matches `^[A-Z0-9]{2,10}$` |

#### Columns of `ledger.wallets` (Wallet)

A member's wallet, which groups their accounts.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `member_id` | uuid | no | FK `members.members.public_id`, UK | The member, by public id |
| `inserted_at` | timestamp | no | — | When the row was created |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `wallets_pkey` | `id` | unique | Primary key |
| `wallets_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `wallets_member_id_index` | `member_id` | unique | One wallet per member; finds it |

#### Columns of `ledger.accounts` (Account)

A balance in one program's currency, of a member or of the system.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; balances are locked in its order |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `program_id` | bigint | no | FK `ledger.programs.id` | The program, which gives the currency |
| `kind` | text | no | — | `member`, `issuance`, `redemption`, or `expiration` |
| `wallet_id` | bigint | yes | FK `ledger.wallets.id` | Present only in a member account |
| `balance` | bigint | yes | — | Present only in a member account; zero or above |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | When the balance last changed |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `accounts_pkey` | `id` | unique | Primary key |
| `accounts_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `accounts_member_program_index` | `wallet_id, program_id` where `wallet_id IS NOT NULL` | unique, partial | One account per wallet and program |
| `accounts_system_kind_index` | `program_id, kind` where `wallet_id IS NULL` | unique, partial | One system account per program and kind |

| Rule | What it enforces |
| --- | --- |
| `accounts_kind` | `kind` is one of the four values |
| `accounts_member_wallet` | `wallet_id` is present exactly for `member` |
| `accounts_member_balance` | `balance` is present exactly for `member` |
| `accounts_balance_not_negative` | `balance` is zero or above |

#### Columns of `ledger.reversal_reasons` (ReversalReason)

The catalog of reasons for a reversal.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `code` | text | no | PK | 1 to 50 lowercase letters and underscores, starting with a letter |
| `name` | text | no | — | A description for people, 1 to 100 code points |
| `inserted_at` | timestamp | no | — | When the row was created |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `reversal_reasons_pkey` | `code` | unique | Primary key |

| Rule | What it enforces |
| --- | --- |
| `reversal_reasons_code_format` | `code` matches `^[a-z][a-z_]{0,49}$` |
| `reversal_reasons_name_length` | `name` has 1 to 100 code points |

#### Columns of `ledger.transactions` (Transaction)

One business operation: an earn, a redemption, or a reversal.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `type` | text | no | — | `earn`, `redeem`, or `reversal` |
| `external_reference` | text | yes | — | The partner's own reference, 1 to 255 code points |
| `idempotency_key` | text | no | UK | 1 to 255 printable ASCII characters; kept forever |
| `request_fingerprint` | bytea | no | — | SHA-256 of the request, 32 bytes; tells a retry from a reused key |
| `reverses_id` | bigint | yes | FK `ledger.transactions.id`, UK | The transaction it reverses; only a reversal has one |
| `reason` | text | yes | FK `ledger.reversal_reasons.code` | The reason, by code; only a reversal has one |
| `acted_by_user_id` | uuid | yes | FK `identity.users.public_id` | The user who recorded it |
| `acted_by_api_key_id` | uuid | yes | FK `identity.api_keys.public_id` | The API key that recorded it |
| `inserted_at` | timestamp | no | — | When it was recorded |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `transactions_pkey` | `id` | unique | Primary key |
| `transactions_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `transactions_idempotency_key_index` | `idempotency_key` | unique | A key is used once on the platform; finds the original of a retry |
| `transactions_reverses_id_index` | `reverses_id` | unique | A transaction is reversed at most once |

| Rule | What it enforces |
| --- | --- |
| `transactions_type` | `type` is one of the three values |
| `transactions_reversal` | `reverses_id` is present exactly for a reversal |
| `transactions_reason` | `reason` is present exactly for a reversal |
| `transactions_idempotency_key_format` | `idempotency_key` is 1 to 255 printable ASCII characters |
| `transactions_request_fingerprint_length` | `request_fingerprint` has 32 bytes |
| `transactions_external_reference_length` | `external_reference` has 1 to 255 code points |
| `transactions_one_actor` | At most one of the user and the API key |
| `transactions_balanced` | Trigger, at commit: it has entries that sum to zero per currency |
| `transactions_immutable` | Trigger: rejects `UPDATE` and `DELETE` |
| `transactions_not_truncated` | Trigger: rejects `TRUNCATE` |
| `transactions_noted` | Trigger: notes the new transaction, so it can take entries |

#### Columns of `ledger.entries` (Ledger.Entry)

Points moved into or out of one account.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `transaction_id` | bigint | no | FK `ledger.transactions.id` | The transaction it belongs to |
| `account_id` | bigint | no | FK `ledger.accounts.id` | The account it moves |
| `amount` | bigint | no | — | Points; positive adds, negative takes away, never zero |
| `inserted_at` | timestamp | no | — | Equal to the transaction's |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `entries_pkey` | `id` | unique | Primary key |
| `entries_account_id_index` | `account_id` | plain | Finds an account's entries, and adds them up |
| `entries_transaction_id_index` | `transaction_id` | plain | Finds a transaction's entries |

| Rule | What it enforces |
| --- | --- |
| `entries_amount_not_zero` | `amount` is not zero |
| `entries_balanced` | Trigger, at commit: the transaction's entries sum to zero per currency |
| `entries_with_new_transaction` | Trigger: rejects an entry of a transaction committed earlier |
| `entries_immutable` | Trigger: rejects `UPDATE` and `DELETE` |
| `entries_not_truncated` | Trigger: rejects `TRUNCATE` |

### Sheet 4. Imports and Webhooks: columns

#### Columns of `imports.imports` (Import)

A file of customers and operations that a partner uploads.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; orders the imports |
| `public_id` | uuid | no | UK | Public identity, generated by the application |
| `partner_id` | uuid | no | FK `partners.partners.public_id` | The partner whose file it is |
| `status` | text | no | — | `processing` or `completed`. Default `processing` |
| `total_rows` | integer | no | — | The file's customers and operations |
| `applied_rows` | integer | no | — | How many are applied. Default `0` |
| `failed_rows` | integer | no | — | How many failed. Default `0` |
| `acted_by_user_id` | uuid | yes | FK `identity.users.public_id` | The user who uploaded it |
| `acted_by_api_key_id` | uuid | yes | FK `identity.api_keys.public_id` | The API key that uploaded it |
| `actor_label` | varchar(255) | no | — | The user's email or the key's name, as it was then |
| `inserted_at` | timestamp | no | — | When it was uploaded |
| `updated_at` | timestamp | no | — | When the row last changed |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `imports_pkey` | `id` | unique | Primary key |
| `imports_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `imports_partner_id_id_index` | `partner_id, id` | plain | Lists a partner's imports, newest first |

| Rule | What it enforces |
| --- | --- |
| `imports_status` | `status` is one of the two values |
| `imports_total_rows_positive` | `total_rows` is above zero |
| `imports_settled_rows_within_total` | The counts are not negative, nor above the total together |
| `imports_one_actor` | Exactly one of the user and the API key |

#### Columns of `imports.rows` (Row)

One line of the file: a customer or an operation.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; pending rows are read in its order |
| `import_id` | bigint | no | FK `imports.imports.id` | The import it belongs to |
| `line` | integer | no | — | Its line of the file, from 1; blank lines count |
| `record` | text | no | — | `customer` or `operation` |
| `customer_reference` | text | no | — | The customer's reference, trimmed |
| `data` | jsonb | no | — | The other fields: name and email, or those of the operation |
| `status` | text | no | — | `pending`, `applied`, or `failed`. Default `pending` |
| `reason` | text | yes | — | Why it failed, as a code; only a failed row has one |
| `transaction_id` | uuid | yes | FK `ledger.transactions.public_id` | The transaction, by public id; only an applied operation has one |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `rows_pkey` | `id` | unique | Primary key |
| `rows_import_id_line_index` | `import_id, line` | unique | One row per line of a file; lists an import's rows |
| `rows_pending_customers_index` | `import_id` where `status = 'pending' AND record = 'customer'` | plain, partial | Finds the imports whose operations must wait |
| `rows_pending_index` | `id` where `status = 'pending'` | plain, partial | Finds the next pending rows, in order |

| Rule | What it enforces |
| --- | --- |
| `rows_record` | `record` is one of the two values |
| `rows_status` | `status` is one of the three values |
| `rows_reason_when_failed` | `reason` is present exactly when it failed |
| `rows_transaction_when_applied` | `transaction_id` is present exactly in an applied operation |

#### Columns of `webhooks.endpoints` (Endpoint)

Where a partner is notified.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `partner_id` | uuid | no | FK `partners.partners.public_id`, UK | The partner notified |
| `url` | text | no | — | An `https` URL, at most 2,048 characters, to a public host; local `http` only outside production |
| `secret` | bytea | no | — | The signing secret, encrypted with AES-256-GCM |
| `enabled` | boolean | no | — | A disabled endpoint records no new events. Default `true` |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | When the row last changed |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `endpoints_pkey` | `id` | unique | Primary key |
| `endpoints_partner_id_index` | `partner_id` | unique | At most one endpoint per partner; finds it |

| Rule | What it enforces |
| --- | --- |
| `url_is_https_or_local` | `url` starts with `https://`, or local `http` with a port |

#### Columns of `webhooks.events` (Event)

A notification to a partner.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal; the delivery job carries it |
| `public_id` | text | no | UK | `evt_` and a UUID, sent as `webhook-id` |
| `partner_id` | uuid | no | FK `partners.partners.public_id` | The partner notified |
| `transaction_id` | uuid | yes | FK `ledger.transactions.public_id`, UK | The movement notified, by public id |
| `import_id` | uuid | yes | FK `imports.imports.public_id`, UK | The import notified, by public id |
| `type` | text | no | — | `transaction.earned`, `transaction.redeemed`, `transaction.reversed`, or `import.completed` |
| `payload` | bytea | no | — | The JSON body, sent unchanged in every attempt |
| `status` | text | no | — | `pending`, `delivered`, or `failed`. Default `pending` |
| `inserted_at` | timestamp | no | — | When the row was created |
| `updated_at` | timestamp | no | — | When its status was last set |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `events_pkey` | `id` | unique | Primary key |
| `events_public_id_index` | `public_id` | unique | Finds a row by its public id |
| `events_import_id_index` | `import_id` | unique | One event per import |
| `events_partner_id_id_index` | `partner_id, id` | plain | Finds a partner's events |
| `events_transaction_id_index` | `transaction_id` | unique | One event per movement |

| Rule | What it enforces |
| --- | --- |
| `type_is_known` | `type` is one of the four values |
| `status_is_known` | `status` is one of the three values |
| `subject_is_of_type` | Exactly one of the transaction and the import, as `type` says |

#### Columns of `webhooks.attempts` (Attempt)

One attempt to deliver an event.

| Column | Type | Null | Key | Description |
| --- | --- | --- | --- | --- |
| `id` | bigint | no | PK | Internal |
| `event_id` | bigint | no | FK `webhooks.events.id` | The event delivered |
| `number` | integer | no | — | From 1, in each event |
| `url` | text | no | — | The endpoint's URL at that moment |
| `status_code` | integer | yes | — | The response's status; null without a response |
| `error` | text | yes | — | The timeout or connection error; null with a response |
| `duration_ms` | integer | no | — | How long it took, in milliseconds |
| `inserted_at` | timestamp | no | — | When it was recorded |

| Index | On | Kind | Use |
| --- | --- | --- | --- |
| `attempts_pkey` | `id` | unique | Primary key |
| `attempts_event_id_number_index` | `event_id, number` | unique | Numbers an event's attempts once; lists them in order |

| Rule | What it enforces |
| --- | --- |
| `has_status_or_error` | Exactly one of `status_code` and `error` |
| `attempts_append_only` | Trigger: rejects `UPDATE`, `DELETE`, and `TRUNCATE` |
