# Ledger use cases

The use cases of the `Ledger` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`ledger_use_cases.pdf`](ledger_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Ledger` context owns the partners' programs, each with its own currency
of points, the members' wallets, one per member, their accounts, one per
program, and the transactions that move points between accounts, each with
entries that sum to zero per currency (D24 to D29).
[The ledger walkthrough](../LEDGER_WALKTHROUGH.md) follows one member through
its tables.

Its facade is `LoyaltyEngine.Ledger`. It depends only on `Audit`, to record
its movements; `Members` and `Partners` call it, and it reaches them only
through ports that bridges implement: `Bridges.LedgerMembers` gives
`Ledger.Ports.MemberLookup` a member's email, and `Bridges.MovementWebhooks`
gives `Ledger.Ports.MovementNotifier` the partner's webhooks (D62). Every
operation but opening a wallet, finding a wallet's id, the member's and the
operator's views, and the reconciliation acts for one partner, given first by
its public id (D45): another partner's program, transaction, or account is not
found. Earning, redeeming, and reversing take their actor, a
`LoyaltyEngine.Audit.Actor`, and record the movement in the audit log in the
same transaction (D74).

The stores implement the other ports: `Ledger.Adapters.Ecto.ProgramStore`,
`Ledger.Adapters.Ecto.WalletStore`, `Ledger.Adapters.Ecto.LedgerStore`, and
`Ledger.Adapters.Ecto.OverviewStore`, for the operator's views. Partner routes
act for the partner of the request's scope (D72); operator routes need an
operator, `403` `operator_required` otherwise (D49); and `/api/v1/me` routes
need a member (D67).

```mermaid
flowchart LR
  Partner[Partner]
  Operator[Operator]
  Member[Member]
  Members[Members]
  Partners[Partners]
  Imports[Imports]

  subgraph Ledger[Ledger]
    LED1([LED-1 Create a program])
    LED2([LED-2 List the programs])
    LED3([LED-3 Open a wallet])
    LED4([LED-4 Fetch a wallet])
    LED5([LED-5 Find a wallet's id])
    LED6([LED-6 List a member's wallets])
    LED7([LED-7 List members' wallets])
    LED8([LED-8 Earn points])
    LED9([LED-9 Redeem points])
    LED10([LED-10 Reverse a transaction])
    LED11([LED-11 Fetch a transaction])
    LED12([LED-12 List a wallet's history])
    LED13([LED-13 List the partner's transactions])
    LED14([LED-14 List a member's movements])
    LED15([LED-15 Summarize the activity])
    LED16([LED-16 Browse the ledger])
    LED17([LED-17 Reconcile the ledger])
  end

  Partners --> LED1
  Members --> LED3
  Imports --> LED5 & LED8 & LED9
  Partner --> LED2 & LED4 & LED6 & LED7 & LED8 & LED9 & LED10
  Partner --> LED11 & LED12 & LED13 & LED15
  Member --> LED14 & LED16
  Operator --> LED16 & LED17
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| LED-1 Create a program | Partners | Onboarding a partner | `CreateProgram` |
| LED-2 List the programs | Partner | `GET /api/v1/programs` | `ListPrograms` |
| LED-3 Open a wallet | Members | Enrolling a new member | `OpenWallet` |
| LED-4 Fetch a wallet | Partner | `GET /api/v1/wallets/:id` | `FetchWallet` |
| LED-5 Find a wallet's id | Imports | An import's operation | `FetchWalletId` |
| LED-6 List a member's wallets | Partner | `GET /api/v1/members/:member_id/wallets` | `ListWallets` |
| LED-7 List members' wallets | Partner | The members and the partner's transactions | `ListWalletsByMembers` |
| LED-8 Earn points | Partner, Imports | `POST /api/v1/wallets/:wallet_id/earn`, an import | `EarnPoints` |
| LED-9 Redeem points | Partner, Imports | `POST /api/v1/wallets/:wallet_id/redeem`, an import | `RedeemPoints` |
| LED-10 Reverse a transaction | Partner | `POST /api/v1/transactions/:transaction_id/reversal` | `ReverseTransaction` |
| LED-11 Fetch a transaction | Partner | `GET /api/v1/transactions/:id` | `FetchTransaction` |
| LED-12 List a wallet's history | Partner | `GET /api/v1/wallets/:wallet_id/transactions` | `ListTransactions` |
| LED-13 List the partner's transactions | Partner | `GET /api/v1/transactions` | `ListPartnerTransactions` |
| LED-14 List a member's movements | Member | `GET /api/v1/me/transactions` | `ListMemberTransactions` |
| LED-15 Summarize the activity | Partner | `GET /api/v1/activity` | `SummarizeActivity` |
| LED-16 Browse the ledger | Operator, member | Operator's partners, members, summary; `GET /api/v1/me/wallets` | `BrowseLedger` |
| LED-17 Reconcile the ledger | Operator | `GET /api/v1/operator/reconciliation` | `ReconcileLedger` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Ledger.UseCases.*`, a port within `Ledger.Ports.*`, and an adapter within
`Ledger.Adapters.*` or `LoyaltyEngine`. A blank cell repeats the one above.
The movements call `MovementNotifier` and `MemberLookup` through their helper
modules.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| LED-1 | `Programs.CreateProgram.call/2` | `ProgramCreator` | `Ecto.ProgramStore.create/1` |
| LED-2 | `Programs.ListPrograms.call/2` | `ProgramDirectory` | `Ecto.ProgramStore.list_by_partner/2` |
| LED-3 | `Wallets.OpenWallet.call/1` | `WalletOpener` | `Ecto.WalletStore.open/1` |
| LED-4 | `Wallets.FetchWallet.call/2` | `WalletDirectory` | `Ecto.WalletStore.fetch/2` |
| LED-5 | `Wallets.FetchWalletId.call/1` | `WalletDirectory` | `Ecto.WalletStore.fetch_id/1` |
| LED-6 | `Wallets.ListWallets.call/3` | `WalletDirectory` | `Ecto.WalletStore.list_wallets_by_member/3` |
| LED-7 | `Wallets.ListWalletsByMembers.call/2` | `WalletDirectory` | `Ecto.WalletStore.list_wallets_by_members/2` |
| LED-8 | `Movements.EarnPoints.call/4` | `PointsMover` | `Ecto.LedgerStore.earn/2` |
| | | `MovementNotifier` | `Bridges.MovementWebhooks.notify/2` |
| | | `Ledger.Ports.MemberLookup` | `Bridges.LedgerMembers.fetch_member_email/1` |
| LED-9 | `Movements.RedeemPoints.call/4` | `PointsMover` | `Ecto.LedgerStore.redeem/2` |
| | | `MovementNotifier` | `Bridges.MovementWebhooks.notify/2` |
| | | `Ledger.Ports.MemberLookup` | `Bridges.LedgerMembers.fetch_member_email/1` |
| LED-10 | `Movements.ReverseTransaction.call/3` | `PointsMover` | `Ecto.LedgerStore.reverse/2` |
| | | `MovementNotifier` | `Bridges.MovementWebhooks.notify/2` |
| | | `Ledger.Ports.MemberLookup` | `Bridges.LedgerMembers.fetch_member_email/1` |
| LED-11 | `Transactions.FetchTransaction.call/2` | `TransactionHistory` | `Ecto.LedgerStore.fetch_transaction/2` |
| LED-12 | `Transactions.ListTransactions.call/3` | `TransactionHistory` | `Ecto.LedgerStore.list_transactions/3` |
| LED-13 | `Transactions.ListPartnerTransactions.call/2` | `TransactionHistory` | `Ecto.LedgerStore.list_partner_transactions/2` |
| LED-14 | `Transactions.ListMemberTransactions.call/2` | `TransactionHistory` | `Ecto.LedgerStore.list_member_transactions/2` |
| LED-15 | `Activity.SummarizeActivity.call/1` | `ActivitySummarizer` | `Ecto.LedgerStore.totals_by_program/1` |
| LED-16 | `Overview.BrowseLedger.programs_by_partners/1` | `LedgerOverview` | `Ecto.OverviewStore.list_programs_by_partners/1` |
| | `Overview.BrowseLedger.wallets_by_members/1` | `LedgerOverview` | `Ecto.OverviewStore.list_wallets_by_members/1` |
| | `Overview.BrowseLedger.platform_totals/0` | `LedgerOverview` | `Ecto.OverviewStore.platform_totals/0` |
| LED-17 | `Reconciliation.ReconcileLedger.call/0` | `LedgerReconciler` | `Ecto.LedgerStore.reconcile/0` |

One function of the facade and two modules of its use cases serve no use case
of their own:

- **Not a use case:** `Ledger.max_amount/0`, the largest amount of one earn or
  redemption, 1,000,000,000 (step 6.16), which `MovementRequest` checks and the
  settings and the API's schema publish.
- **Not a use case:** `Movements.NotifiedMovement`, which runs a movement and
  its notification in one transaction (D62), and `Movements.MovementEntry`,
  which builds a movement's audit entry (D58). They are helpers of LED-8,
  LED-9, and LED-10, which call their ports through them.
- **Note.** `Ledger.Ports.MemberLookup` is named in full: `Identity` has a
  port of the same name.

## LED-1. Create a program

A partner gets a program, with its name and a currency of points unique on the
platform, and its system accounts.

- **Actor:** Partners, when an operator or a release onboards a partner
  (PAR-1).
- **Entry points:** `Partners.UseCases.OnboardPartner`, inside its
  transaction; no endpoint creates a program.
- **Facade:** `Ledger.create_program/2`.
- **Module:** `Ledger.UseCases.Programs.CreateProgram`.
- **Ports:** `ProgramCreator`, in `Ecto.ProgramStore.create/1`.
- **Trigger:** onboarding a partner, with the program's name, the partner's
  by default, and its currency.
- **Input:** the partner's public id; `name`, required, trimmed, at most 100
  code points; and `currency`, 2 to 10 capital letters or digits.
- **Output:** `{:ok, program}`, a `Ledger.Program`; onboarding answers with the
  partner and its program.
- **Preconditions:** the partner is being registered in the same transaction.

```mermaid
sequenceDiagram
  participant P as Partners
  participant L as Ledger
  participant DB as PostgreSQL

  P->>L: create_program(partner_id, attrs)
  L->>L: cast the partner id, validate the program
  L->>DB: insert the program, issuance and redemption accounts
  L-->>P: the program
```

**Main flow:**

1. The use case casts the partner's public id.
2. `Ledger.Program.create_changeset/2` trims the name and validates both
   fields.
3. In one transaction, which joins onboarding's, the store inserts the program
   and its two system accounts, `issuance` and `redemption`.

**Alternative flows and errors:**

- **Invalid values:** `{:error, {:invalid, errors}}`, `required`, `too_long`,
  or `invalid_format`; onboarding reports the name as `programName`.
- **Currency taken:** `currency_taken`, by the unique index.
- **A partner id that is not a UUID:** `partner_not_found`.

**Postconditions:**

- The program has its two system accounts, which keep no balance; its
  currency is never reused.

**Tables and other contexts:**

- **Tables:** `ledger.programs`, `ledger.accounts`.
- **Other contexts:** none; onboarding records `partner_onboarded` in the
  audit log, with the program.
- **Note.** A partner has one program, made when it is onboarded; no use case
  adds another or renames it.

## LED-2. List the programs

A partner pages through its programs.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/programs`, with `page[number]` and
  `page[size]`.
- **Facade:** `Ledger.list_programs/2`.
- **Module:** `Ledger.UseCases.Programs.ListPrograms`.
- **Ports:** `ProgramDirectory`, in `Ecto.ProgramStore.list_by_partner/2`.
- **Trigger:** the partner's back office shows its programs and currencies.
- **Input:** the partner's public id and the page (D18).
- **Output:** a listing of `Ledger.Program`, its `total`, and the `page`. The
  API answers `200` with the `programs` resources, their `name` and
  `currency`, the page links, and `meta.total`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/programs
  A->>L: list_programs(partner_id, page)
  L->>DB: select a page of the partner's programs, and count them
  A-->>C: 200, the programs
```

**Main flow:**

1. `Infrastructure.Page.new/1` validates the page (D18).
2. The store reads the partner's programs in their order of insertion, and
   counts them.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, `400`.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": [{"type": "programs", "id": "7e1c…",
  "attributes": {"name": "Coffee Club", "currency": "BEANS"}}],
 "meta": {"total": 1}}
```

**Tables and other contexts:**

- **Tables:** `ledger.programs`.
- **Other contexts:** none.

## LED-3. Open a wallet

A new member gets their wallet, which holds an account per program once they
move points in it.

- **Actor:** Members, when a partner enrols a customer whose email is new on
  the platform (MEM-1).
- **Entry points:** `Members.UseCases.EnrolMember`, inside its transaction.
- **Facade:** `Ledger.open_wallet/1`.
- **Module:** `Ledger.UseCases.Wallets.OpenWallet`.
- **Ports:** `WalletOpener`, in `Ecto.WalletStore.open/1`.
- **Trigger:** a new member is created.
- **Input:** the member's public id.
- **Output:** `{:ok, wallet}`, a `Ledger.Wallet` without accounts.
- **Preconditions:** the member has no wallet.

```mermaid
sequenceDiagram
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL

  M->>L: open_wallet(member_id)
  L->>DB: insert the wallet
  L-->>M: the wallet, without accounts
```

**Main flow:**

1. In the caller's transaction, the store inserts the wallet with a new public
   id and the member's public id.

**Alternative flows and errors:**

- **Wallet exists:** `wallet_exists`, by the unique index on the member; the
  enrolment fails and rolls back.

**Postconditions:**

- The member has exactly one wallet; its accounts open with the first
  movement in each program (LED-8).

**Tables and other contexts:**

- **Tables:** `ledger.wallets`.
- **Other contexts:** none; the wallet keeps the member's public id, the
  only link between the two contexts.

## LED-4. Fetch a wallet

A partner reads a wallet with its balance in each of the partner's programs.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/wallets/:id`.
- **Facade:** `Ledger.fetch_wallet/2`.
- **Module:** `Ledger.UseCases.Wallets.FetchWallet`.
- **Ports:** `WalletDirectory`, in `Ecto.WalletStore.fetch/2`.
- **Trigger:** the partner's systems show a member's points.
- **Input:** the partner's public id and the wallet's public id.
- **Output:** `{:ok, wallet}`, with the accounts of the partner's programs.
  The API answers `200` with the `wallets` resource, its member, and its
  `accounts`, each with its `currency` and `balance`, in `included`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/wallets/:id
  A->>L: fetch_wallet(partner_id, id)
  L->>DB: select the wallet and the partner's accounts
  A-->>C: 200, the wallet and its accounts
```

**Main flow:**

1. The use case casts the public id; one that is not a UUID is not found
   without a lookup.
2. The store reads the wallet with its accounts in the partner's programs.

**Alternative flows and errors:**

- **Unknown wallet:** `{:error, :not_found}`, `404`.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": {"type": "wallets", "id": "3f1c9d72-…",
  "relationships": {"member": {"data": {"type": "members", "id": "8b0e…"}},
    "accounts": {"data": [{"type": "accounts", "id": "a71…"}]}}},
 "included": [{"type": "accounts", "id": "a71…",
  "attributes": {"currency": "BEANS", "balance": 100}}]}
```

**Tables and other contexts:**

- **Tables:** `ledger.wallets`, `ledger.accounts`, `ledger.programs`.
- **Other contexts:** none.
- **Review.** Any partner that knows a wallet's public id reads it, with its
  own accounts only, whether or not it enrolled its member.

## LED-5. Find a wallet's id

An import finds the wallet of the member whose points it moves.

- **Actor:** Imports, for an operation row of a partner's file.
- **Entry points:** `Imports.UseCases.ApplyOperation`, after
  `Members.fetch_member_by_reference/2` finds the customer (MEM-4).
- **Facade:** `Ledger.fetch_wallet_id/1`.
- **Module:** `Ledger.UseCases.Wallets.FetchWalletId`.
- **Ports:** `WalletDirectory`, in `Ecto.WalletStore.fetch_id/1`.
- **Trigger:** an import's earn or redemption row.
- **Input:** the member's public id.
- **Output:** `{:ok, wallet_id}`, without loading the wallet or its accounts.
- **Preconditions:** the partner enrolled the member.

```mermaid
sequenceDiagram
  participant I as Imports
  participant L as Ledger
  participant DB as PostgreSQL

  I->>L: fetch_wallet_id(member_id)
  L->>DB: select the wallet's public id
  L-->>I: the wallet's id
  I->>L: earn_points or redeem_points
```

**Main flow:**

1. The store reads the public id of the member's wallet.

**Alternative flows and errors:**

- **No wallet:** `{:error, :not_found}`. Every member gets a wallet when they
  are created (LED-3), so an import treats it as impossible.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `ledger.wallets`.
- **Other contexts:** none.

## LED-6. List a member's wallets

A partner reads the wallets of a member it enrolled, with its own accounts.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/members/:member_id/wallets`, which first
  checks with `Members.fetch_member/2` that the partner enrolled the member.
- **Facade:** `Ledger.list_wallets/3`.
- **Module:** `Ledger.UseCases.Wallets.ListWallets`.
- **Ports:** `WalletDirectory`, in `Ecto.WalletStore.list_wallets_by_member/3`.
- **Trigger:** the partner opens a member's balances.
- **Input:** the partner's public id, the member's public id, and the page
  (D18).
- **Output:** a listing of `Ledger.Wallet`, with the partner's accounts, its
  `total`, the `page`, and the member's id. The API answers `200` with the
  `wallets` resources and their accounts in `included`.
- **Preconditions:** the partner enrolled the member, which the API checks.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/members/:member_id/wallets
  A->>A: Members.fetch_member(partner_id, member_id)
  A->>L: list_wallets(partner_id, member_id, page)
  L->>DB: select a page of wallets, with the partner's accounts
  A-->>C: 200, the wallets
```

**Main flow:**

1. The use case casts the member's public id and validates the page.
2. The store reads the member's wallets, with their accounts in the partner's
   programs, and counts them.

**Alternative flows and errors:**

- **A member id that is not a UUID,** or one the partner did not enrol:
  `404`.
- **No wallets:** the API answers `404`, since every member has one.
- **Invalid page:** `invalid_page`, `400`.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `ledger.wallets`, `ledger.accounts`, `ledger.programs`.
- **Other contexts:** the API checks the enrolment with `Members`.

## LED-7. List members' wallets

The API includes the wallets of a page of members in one lookup.

- **Actor:** a partner, through the members' and the transactions' views.
- **Entry points:** `POST /api/v1/members`, `GET /api/v1/members`, and
  `GET /api/v1/members/:id`, in `LoyaltyEngineApi.Members.Controller`;
  `GET /api/v1/transactions`, for the members its transactions lead to (D50).
- **Facade:** `Ledger.list_wallets_by_members/2`.
- **Module:** `Ledger.UseCases.Wallets.ListWalletsByMembers`.
- **Ports:** `WalletDirectory`, in `Ecto.WalletStore.list_wallets_by_members/2`.
- **Trigger:** a page of members, or of transactions, is answered.
- **Input:** the partner's public id and the members' public ids.
- **Output:** a map from each member's public id to their wallets, with the
  partner's accounts, `[]` for none.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  A->>L: list_wallets_by_members(partner_id, member_ids)
  L->>DB: select the members' wallets, with the partner's accounts
  L-->>A: the wallets of each member
```

**Main flow:**

1. The store reads the wallets of every given member in one query.
2. The use case gives `[]` to each member without one.

**Alternative flows and errors:**

- None: unknown members map to `[]`.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `ledger.wallets`, `ledger.accounts`, `ledger.programs`.
- **Other contexts:** the API reads the members from `Members`.

## LED-8. Earn points

A partner awards a member points in its program, once per idempotency key.

- **Actor:** a partner, through its systems or its staff; Imports, for an
  earn row, as the actor of its upload.
- **Entry points:** `POST /api/v1/wallets/:wallet_id/earn`, in
  `LoyaltyEngineApi.Transactions.Controller`;
  `Imports.UseCases.ApplyOperation`, without a notice.
- **Facade:** `Ledger.earn_points/4`.
- **Module:** `Ledger.UseCases.Movements.EarnPoints`.
- **Ports:** `PointsMover`, in `Ecto.LedgerStore.earn/2`;
  `MovementNotifier`, in `Bridges.MovementWebhooks.notify/2`;
  `Ledger.Ports.MemberLookup`, in
  `Bridges.LedgerMembers.fetch_member_email/1`.
- **Trigger:** a purchase or a promotion earns a customer points.
- **Input:** the partner's public id; `wallet_id`; `currency`, the program's;
  `amount`, an integer from 1 to `Ledger.max_amount/0`; an optional
  `externalReference` of at most 255 code points; the `Idempotency-Key`, 1 to
  255 printable ASCII characters; the actor; and the option `notify`.
- **Output:** `{:ok, transaction}`, a `Ledger.Transaction` with its entries.
  The API answers `201` with the `transactions` resource, its `Location`, and
  the member account, with its new balance, in `included`; a retry answers the
  same.
- **Preconditions:** the wallet exists, and the partner has a program of that
  currency.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant W as Webhooks
  participant DB as PostgreSQL

  C->>A: POST /api/v1/wallets/:wallet_id/earn
  A->>L: earn_points(partner_id, attrs, actor)
  L->>DB: begin
  L->>L: validate the request, fingerprint it
  L->>DB: open the member account if missing
  L->>DB: insert the transaction and two entries, add to the balance
  L->>W: notify the movement
  L->>DB: insert the audit entry
  L->>DB: commit, entries checked to sum to zero
  A-->>C: 201, the transaction and the account
```

**Main flow:**

1. The API reads the transactions document and the `Idempotency-Key` header.
2. In one transaction, through `Audit.record_with/4`:
   1. `MovementRequest` validates the request and fingerprints it, without
      the key (D28); the actor is kept on it, outside the fingerprint (D52);
   2. the store finds the wallet and the partner's program of the currency,
      opens the member account if missing, inserts the transaction under its
      key, an entry out of `issuance` and one into the member account, and
      adds the amount to the balance (D27);
   3. `Movements.NotifiedMovement` records the partner's webhook event, unless
      `notify: false` (D62);
   4. the use case records the actor's `points_earned`, with the member's
      email, the amount, the currency, and the program (D74).
3. The API answers `201` with the transaction's path in `Location`.

**Alternative flows and errors:**

- **Invalid values:** `{:error, {:invalid, errors}}`, `422` per attribute:
  `required`, `not_positive`, `too_large`, `too_long`, `invalid_format`. An
  invalid key answers `400` `invalid_idempotency_key`, and a missing one
  `400` `idempotency_key_missing`.
- **Unknown wallet,** or an id that is not a UUID: `wallet_not_found`, `404`.
- **Unknown currency:** `program_not_found`, `422` `unknown_currency`.
- **Retry:** the same key and request return the original transaction,
  earning, notifying, and recording nothing new; the same key with another
  request: `idempotency_key_reused`, `422`.
- **An id from the client:** `403` `client_generated_id`.

**Postconditions:**

- The transaction's entries sum to zero; the balance grew by the amount; the
  transaction, entries, account, event, and audit entry commit together or
  not at all.

**Example:**

```http
POST /api/v1/wallets/3f1c9d72-…/earn
Idempotency-Key: order-42
Content-Type: application/vnd.api+json

{"data": {"type": "transactions",
  "attributes": {"currency": "BEANS", "amount": 100}}}
```

**Tables and other contexts:**

- **Tables:** `ledger.transactions`, `ledger.entries`, `ledger.accounts`,
  `ledger.wallets`, `ledger.programs`, `webhooks.events`, `audit.entries`.
- **Other contexts:** `Webhooks.record_movement/2` through the bridge,
  `Members.fetch_any_member/1` for the email, and `Audit.record_with/4`.
- **Review.** The partner moves any wallet whose public id it knows: the
  ledger does not check that it enrolled the wallet's member (D45 scopes the
  program, not the wallet).

## LED-9. Redeem points

A partner spends a member's points in its program, never below zero.

- **Actor:** a partner; Imports, for a redemption row, as the actor of its
  upload.
- **Entry points:** `POST /api/v1/wallets/:wallet_id/redeem`;
  `Imports.UseCases.ApplyOperation`, without a notice.
- **Facade:** `Ledger.redeem_points/4`.
- **Module:** `Ledger.UseCases.Movements.RedeemPoints`.
- **Ports:** `PointsMover`, in `Ecto.LedgerStore.redeem/2`;
  `MovementNotifier`, in `Bridges.MovementWebhooks.notify/2`;
  `Ledger.Ports.MemberLookup`, in
  `Bridges.LedgerMembers.fetch_member_email/1`.
- **Trigger:** a customer spends points on a reward.
- **Input:** as LED-8.
- **Output:** as LED-8, with the debited balance.
- **Preconditions:** as LED-8, and the member account covers the amount.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: POST /api/v1/wallets/:wallet_id/redeem
  A->>L: redeem_points(partner_id, attrs, actor)
  L->>DB: begin
  L->>DB: insert the transaction and two entries
  L->>DB: subtract where the balance covers it
  alt covered
    L->>DB: event and audit entry, commit
    A-->>C: 201, the transaction and the account
  else not covered
    L->>DB: roll back
    A-->>C: 422 insufficient_balance
  end
```

**Main flow:**

1. As LED-8, but the store inserts an entry out of the member account and one
   into `redemption`, and subtracts the amount with one conditional update,
   only where the balance covers it (D31).
2. The use case records the actor's `points_redeemed`, and notifies the
   movement unless `notify: false`.

**Alternative flows and errors:**

- **Insufficient balance:** `insufficient_balance`, `422`; nothing is stored.
  Two redemptions at once cannot both spend the same points.
- **No member account in the program** is an insufficient balance.
- The other errors and the retry are those of LED-8.

**Postconditions:**

- No balance is ever negative: the conditional update and a check constraint
  both forbid it.

**Tables and other contexts:**

- **Tables and other contexts:** as LED-8.

## LED-10. Reverse a transaction

A partner undoes an earn or a redemption with a compensating transaction,
once, giving a reason.

- **Actor:** a partner.
- **Entry points:** `POST /api/v1/transactions/:transaction_id/reversal`.
- **Facade:** `Ledger.reverse_transaction/3`.
- **Module:** `Ledger.UseCases.Movements.ReverseTransaction`.
- **Ports:** `PointsMover`, in `Ecto.LedgerStore.reverse/2`;
  `MovementNotifier`, in `Bridges.MovementWebhooks.notify/2`;
  `Ledger.Ports.MemberLookup`, in
  `Bridges.LedgerMembers.fetch_member_email/1`.
- **Trigger:** a purchase is refunded, or a reward is not delivered.
- **Input:** the partner's public id; `transaction_id`; `reason`, a code of
  the `reversal_reasons` catalog (D32); an optional `externalReference`; the
  `Idempotency-Key`; and the actor.
- **Output:** `{:ok, transaction}`, the reversal, which refers to the
  original. The API answers `201` as LED-8, with `reverses`.
- **Preconditions:** the original is the partner's earn or redemption, not
  yet reversed.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: POST /api/v1/transactions/:id/reversal
  A->>L: reverse_transaction(partner_id, attrs, actor)
  L->>DB: begin
  L->>DB: check the reason, select the original
  L->>DB: insert the reversal, the opposite entries
  L->>DB: change the balances, debits conditionally
  L->>DB: event and audit entry, commit
  A-->>C: 201, the reversal
```

**Main flow:**

1. `ReversalRequest` validates the request and fingerprints it.
2. In one transaction, through `Audit.record_with/4`, the store checks the
   reason, reads the partner's original, inserts the reversal with the
   original's entries with opposite signs, and changes the member balances in
   ascending account id; the use case notifies the movement and records the
   actor's `transaction_reversed`, with the reversed transaction's id.

**Alternative flows and errors:**

- **Unknown transaction,** another partner's, or an id that is not a UUID:
  `transaction_not_found`, `404`.
- **Unknown reason:** `unknown_reason`, `422` on `reason`.
- **Already reversed:** `already_reversed`, `422`, by the unique index on
  `reverses_id`; a reversal is `not_reversible`, `422`.
- **Spent points:** reversing an earn whose points were spent:
  `insufficient_balance`, `422`.
- The validation errors and the retry are those of LED-8.

**Postconditions:**

- The original never changes; it is reversed at most once.

**Example:**

```json
{"data": {"type": "transactions", "attributes": {"reason": "refund"}}}
```

**Tables and other contexts:**

- **Tables:** as LED-8, and `ledger.reversal_reasons`.
- **Other contexts:** as LED-8.
- **Note.** Imports never reverse: a reversal always comes from the API, and
  is always notified.

## LED-11. Fetch a transaction

A partner reads one of its transactions, with its entries and the member
accounts they touch.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/transactions/:id`, and the `Location` of a
  movement.
- **Facade:** `Ledger.fetch_transaction/2`.
- **Module:** `Ledger.UseCases.Transactions.FetchTransaction`.
- **Ports:** `TransactionHistory`, in `Ecto.LedgerStore.fetch_transaction/2`.
- **Trigger:** the partner checks a movement.
- **Input:** the partner's public id and the transaction's public id.
- **Output:** `{:ok, transaction}`, with its entries, their accounts with
  their current balances, and the transaction it reverses. The API answers
  `200` with the `transactions` resource: its `kind`, `reason`,
  `externalReference`, `insertedAt`, `entries`, and its `accounts`,
  `reverses`, and `actor` (D52).
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/transactions/:id
  A->>L: fetch_transaction(partner_id, id)
  L->>DB: select the partner's transaction, with its entries
  A-->>C: 200, the transaction
```

**Main flow:**

1. The use case casts the public id.
2. The store reads the transaction if one of its entries is in an account of
   the partner's programs, with its entries and accounts.

**Alternative flows and errors:**

- **Unknown transaction,** another partner's, or an id that is not a UUID:
  `{:error, :not_found}`, `404`.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": {"type": "transactions", "id": "c40e…",
  "attributes": {"kind": "earn", "reason": null, "externalReference": null,
    "entries": [{"account": "i9…", "currency": "BEANS", "amount": -100},
                {"account": "a71…", "currency": "BEANS", "amount": 100}]},
  "relationships": {"actor": {"data": {"type": "apiKeys", "id": "k2…"}}}}}
```

**Tables and other contexts:**

- **Tables:** `ledger.transactions`, `ledger.entries`, `ledger.accounts`,
  `ledger.programs`, `ledger.wallets`.
- **Other contexts:** none.

## LED-12. List a wallet's history

A partner pages through the transactions of a wallet in its programs, newest
first.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/wallets/:wallet_id/transactions`, with
  `page[number]` and `page[size]`.
- **Facade:** `Ledger.list_transactions/3`.
- **Module:** `Ledger.UseCases.Transactions.ListTransactions`.
- **Ports:** `TransactionHistory`, in `Ecto.LedgerStore.list_transactions/3`.
- **Trigger:** the partner shows a member's history.
- **Input:** the partner's public id, the wallet's public id, and the page
  (D18).
- **Output:** a listing of transactions, loaded as in LED-11, its `total`,
  the `page`, and the wallet's id. The API answers `200` with the
  `transactions` resources, their member accounts in `included`, the page
  links, and `meta.total`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/wallets/:wallet_id/transactions
  A->>L: list_transactions(partner_id, wallet_id, page)
  L->>DB: select the wallet, then a page of its transactions
  A-->>C: 200, the transactions
```

**Main flow:**

1. The use case casts the wallet's id and validates the page.
2. The store finds the wallet, then reads the partner's transactions with an
   entry in one of its accounts, newest first, the id breaking ties, and
   counts them.

**Alternative flows and errors:**

- **Unknown wallet,** or an id that is not a UUID: `not_found`, `404`.
- **Invalid page:** `invalid_page`, `400`.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** as LED-11.
- **Other contexts:** none.

## LED-13. List the partner's transactions

A partner pages through all its transactions, newest first, with the members
they lead to.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/transactions`, with `page[number]` and
  `page[size]`.
- **Facade:** `Ledger.list_partner_transactions/2`.
- **Module:** `Ledger.UseCases.Transactions.ListPartnerTransactions`.
- **Ports:** `TransactionHistory`, in
  `Ecto.LedgerStore.list_partner_transactions/2`.
- **Trigger:** the partner's back office shows its latest movements.
- **Input:** the partner's public id and the page (D18).
- **Output:** a listing of transactions, its `total`, and the `page`. The API
  answers `200` with the `transactions` resources and, in `included`, their
  member accounts, the accounts' wallets, and their members as the partner
  enrolled them (D50).
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant M as Members
  participant DB as PostgreSQL

  C->>A: GET /api/v1/transactions
  A->>L: list_partner_transactions(partner_id, page)
  L->>DB: select a page of the partner's transactions
  A->>M: list_members_by_ids(partner_id, member_ids)
  A->>L: list_wallets_by_members(partner_id, member_ids)
  A-->>C: 200, the transactions and their members
```

**Main flow:**

1. `Infrastructure.Page.new/1` validates the page.
2. The store reads the transactions with an entry in the partner's programs,
   newest first, and counts them.
3. The API adds the members, through `Members.list_members_by_ids/2` (MEM-4),
   and their wallets (LED-7).

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, `400`.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** as LED-11.
- **Other contexts:** the API reads the members from `Members`.

## LED-14. List a member's movements

A signed-in member pages through their movements in every partner's program
(D67).

- **Actor:** a member, signed in.
- **Entry points:** `GET /api/v1/me/transactions`, in
  `LoyaltyEngineApi.MemberWallets.Controller`.
- **Facade:** `Ledger.list_member_transactions/2`.
- **Module:** `Ledger.UseCases.Transactions.ListMemberTransactions`.
- **Ports:** `TransactionHistory`, in
  `Ecto.LedgerStore.list_member_transactions/2`.
- **Trigger:** the member opens their history.
- **Input:** the public ids of the user's members, from
  `Identity.member_ids/1`, and the page (D18).
- **Output:** a listing of `Ledger.MemberMovement`, each with its signed
  amount for the member, its program, and its reason, the `total`, and the
  `page`. The API answers `200` with `memberMovements`, each with the
  partner's and the program's names.
- **Preconditions:** the user is a member (D67).

```mermaid
sequenceDiagram
  participant U as Member
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  U->>A: GET /api/v1/me/transactions
  A->>L: list_member_transactions(member_ids, page)
  L->>DB: select a page of the members' transactions
  L->>L: each as the member's movement
  A-->>U: 200, the movements
```

**Main flow:**

1. `Infrastructure.Page.new/1` validates the page.
2. The store reads the transactions with an entry in the members' wallets,
   in every program, newest first, and counts them.
3. `Ledger.MemberMovement` gives each one the member's signed amount.
4. The API adds the partners' names from `Partners`.

**Alternative flows and errors:**

- **Not a member:** `403`, before the use case.
- **Invalid page:** `invalid_page`, `400`.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": [{"type": "memberMovements", "id": "c40e…",
  "attributes": {"kind": "earn", "amount": 100, "reason": null,
    "partnerName": "Coffee Club", "programName": "Coffee Club",
    "currency": "BEANS"}}]}
```

**Tables and other contexts:**

- **Tables:** as LED-11.
- **Other contexts:** the API reads the member ids from `Identity` and the
  partners' names from `Partners`.

## LED-15. Summarize the activity

A partner's dashboard shows the net points of each of its programs (D50).

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/activity`, with the partner's number of
  members.
- **Facade:** `Ledger.summarize_activity/1`.
- **Module:** `Ledger.UseCases.Activity.SummarizeActivity`.
- **Ports:** `ActivitySummarizer`, in `Ecto.LedgerStore.totals_by_program/1`.
- **Trigger:** the partner opens its dashboard.
- **Input:** the partner's public id.
- **Output:** the `programs`, each with its program, `earned` less reversed
  earns, `redeemed` less reversed redemptions, and `outstanding`. The API
  answers `200` with the `activities` resource, with `memberCount`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/activity
  A->>A: Members.count_enrolments_by_partners([partner_id])
  A->>L: summarize_activity(partner_id)
  L->>DB: sum the system accounts' entries per program
  A-->>C: 200, the members and the programs' totals
```

**Main flow:**

1. The store sums, per program of the partner, the entries of its
   `issuance` and `redemption` accounts: an earn takes from issuance, a
   redemption gives to redemption, and a reversal undoes either.
2. The API adds the partner's number of members (MEM-5).

**Alternative flows and errors:**

- None: a partner without movements has zero totals.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": {"type": "activities", "id": "5d2a…",
  "attributes": {"memberCount": 42, "programs": [{"name": "Coffee Club",
    "currency": "BEANS", "earned": 900, "redeemed": 300,
    "outstanding": 600}]}}}
```

**Tables and other contexts:**

- **Tables:** `ledger.programs`, `ledger.accounts`, `ledger.entries`.
- **Other contexts:** the API reads the count from `Members`.

## LED-16. Browse the ledger

An operator sees every partner's programs, every member's wallets, and the
platform's totals (D49, D53); a member sees their own wallets (D67).

- **Actor:** an operator; a member, for their own wallets.
- **Entry points:**
  - `GET /api/v1/operator/partners` and `GET /api/v1/operator/partners/:id`,
    each partner's programs;
  - `GET /api/v1/operator/members` and `GET /api/v1/operator/members/:id`,
    each member's wallets in every program;
  - `GET /api/v1/operator/summary`, the platform's totals per program;
  - `GET /api/v1/me/wallets`, the member's balances in every program.
- **Facade:** `Ledger.list_programs_by_partners/1`,
  `Ledger.list_wallets_in_every_program/1`, and `Ledger.summarize_platform/0`.
- **Module:** `Ledger.UseCases.Overview.BrowseLedger`.
- **Ports:** `LedgerOverview`, in
  `Ecto.OverviewStore.list_programs_by_partners/1`,
  `Ecto.OverviewStore.list_wallets_by_members/1`, and
  `Ecto.OverviewStore.platform_totals/0`.
- **Trigger:** an operator browses the back office; a member opens their
  balances.
- **Input:** partners' public ids; members' public ids; or nothing.
- **Output:** a map from each partner to its programs, `[]` for none; a map
  from each member to their wallets with every program's accounts, `[]` for
  none; or the totals of every program, as LED-15.
- **Preconditions:** an operator, `403` `operator_required` otherwise; or a
  member, who gives only their own ids (D67).

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/summary
  A->>L: summarize_platform()
  L->>DB: sum the system accounts' entries of every program
  A->>A: the partners' names, the counts
  A-->>O: 200, the platform's summary
```

**Main flow:**

1. Listing, the store reads the programs, or the wallets with all their
   accounts, of the given ids in one query, and the use case gives `[]` to
   each id without any.
2. Summing, the store sums every program's system accounts, as LED-15 does
   for one partner.

**Alternative flows and errors:**

- None in the ledger: the API answers `403` to anyone else.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `ledger.programs`, `ledger.wallets`, `ledger.accounts`,
  `ledger.entries`.
- **Other contexts:** the API reads partners from `Partners`, members from
  `Members`, and the member's ids from `Identity`.
- **Note.** These reads cross every partner, so they stay out of the partner
  routes.

## LED-17. Reconcile the ledger

An operator checks the whole ledger and gets its discrepancies, never a
correction (D34, D55).

- **Actor:** an operator.
- **Entry points:** `GET /api/v1/operator/reconciliation`.
- **Facade:** `Ledger.reconcile/0`.
- **Module:** `Ledger.UseCases.Reconciliation.ReconcileLedger`.
- **Ports:** `LedgerReconciler`, in `Ecto.LedgerStore.reconcile/0`.
- **Trigger:** an operator checks the ledger's health.
- **Input:** nothing.
- **Output:** `{:ok, discrepancies}`, each a `Ledger.Discrepancy`:
  `unbalanced_transaction`, a transaction whose entries do not sum to zero in
  a currency, or `balance_mismatch`, a member account whose balance is not the
  sum of its entries. The API answers `200` with the `reconciliations`
  resource, `reconciled`, and its `discrepancies`.
- **Preconditions:** an operator.

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant L as Ledger
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/reconciliation
  A->>L: reconcile()
  L->>DB: sum each transaction's entries per currency
  L->>DB: compare each member balance with its entries
  A-->>O: 200, reconciled or the discrepancies
```

**Main flow:**

1. The store sums the entries of every transaction per currency and keeps
   those that are not zero.
2. It compares each member account's balance with the sum of its entries and
   keeps the differences.

**Alternative flows and errors:**

- None: a ledger that reconciles answers `reconciled: true` and no
  discrepancies.

**Postconditions:**

- Nothing changes: the check reports and never corrects.

**Example:**

```json
{"data": {"type": "reconciliations", "id": "ledger",
  "attributes": {"reconciled": false, "discrepancies": [{
    "kind": "balance_mismatch", "subject": {"type": "accounts", "id": "a71…"},
    "currency": "BEANS", "expected": 100, "actual": 500}]}}}
```

**Tables and other contexts:**

- **Tables:** `ledger.transactions`, `ledger.entries`, `ledger.accounts`,
  `ledger.programs`.
- **Other contexts:** none.
- **Note.** It reads the whole ledger in one request; the database's triggers
  already forbid unbalanced transactions at commit, so a discrepancy means a
  change outside the ledger's code.
