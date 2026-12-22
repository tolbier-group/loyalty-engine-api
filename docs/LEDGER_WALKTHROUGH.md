# Ledger walkthrough

This document follows one member through every use case of section 6, step by
step, and shows which rows of [the data model](DATA_MODEL.md) each step reads,
inserts, or updates. [The use cases](USE_CASES.md) define what each operation
does and why; this document shows how the tables change.

Registration, the earn, the redemption, and the reversal exist today in the
domain, with their retries, and step 6.11 verified them under concurrency
against PostgreSQL. Step 6.12 added the reconciliation, step 6.13 the API
endpoints and the balances, and step 6.14 the history.

## The pieces

| Piece | Table | Context | In one sentence |
| --- | --- | --- | --- |
| Member | `members` | `Members` | A person, identified everywhere by a public id |
| Wallet | `wallets` | `Ledger` | The member's container of accounts, one wallet per member |
| Program | `programs` | `Ledger` | A loyalty program with its own currency of points |
| Account | `accounts` | `Ledger` | A balance in one program's currency |
| Transaction | `transactions` | `Ledger` | One business operation: earn, redeem, or reversal |
| Entry | `entries` | `Ledger` | A signed amount moved into or out of one account |

There are two kinds of account:

- A **member account** belongs to a wallet and to one program. It stores its
  `balance`, which never goes below zero.
- A **system account** belongs only to a program, and represents the outside
  of the ledger: `issuance` is where points come from, `redemption` and
  `expiration` where they go. It stores no balance: its balance is the sum of
  its entries, and may be negative.

Three rules hold for every operation:

1. A transaction has two or more entries, and its entries sum to zero per
   currency. Points are never created or destroyed, only moved.
2. Transactions and entries are never changed or deleted, and no entry is
   added to a transaction after its commit. A mistake is corrected by a new
   transaction.
3. Each operation records its transaction, its entries, and the member's new
   balance in one database transaction: all of it, or nothing.

```mermaid
erDiagram
  MEMBERS ||--|| WALLETS : "owns, by public_id"
  WALLETS ||--o{ ACCOUNTS : holds
  PROGRAMS ||--o{ ACCOUNTS : "sets the currency of"
  TRANSACTIONS ||--|{ ENTRIES : has
  ACCOUNTS ||--o{ ENTRIES : receives
```

The rows below show only the columns that matter, and short ids such as `w1`
instead of UUIDs.

## Step 0. The starting point

A migration creates the demo program and its system accounts in every
environment.

`programs`

| id | name | currency |
| --- | --- | --- |
| 1 | Demo program | DEMO |

`accounts`

| id | program_id | kind | wallet_id | balance |
| --- | --- | --- | --- | --- |
| 1 | 1 | issuance | — | — |
| 2 | 1 | redemption | — | — |

No transactions and no entries yet.

## Step 1. Register a member

Implemented since section 5. A client sends Ada's name and email.

1. `Members` validates the name and the email, and inserts the member.
2. `Ledger` opens her wallet, which points to the member's public id.
3. Both inserts run in one transaction: there is never a member without a
   wallet.

`members`

| id | public_id | name | email |
| --- | --- | --- | --- |
| 1 | m1 | Ada | `ada@example.com` |

`wallets`

| id | public_id | member_id |
| --- | --- | --- |
| 1 | w1 | m1 |

The wallet has no accounts yet: Ada has no points in any program.

## Step 2. Earn 100 points

Implemented in the domain since step 6.8, as `Ledger.earn_points/4`. The
partner awards Ada 100 DEMO for a purchase, with the idempotency key
`order-42`.

1. Find the wallet `w1` and the program `DEMO`.
2. Open Ada's member account in `DEMO`, because it does not exist yet, with a
   balance of zero. It is opened in the same database transaction, so it is
   undone if the earn fails.
3. Insert the transaction, with the key and a fingerprint of the request.
4. Insert two entries: −100 from `issuance`, +100 into Ada's account. They sum
   to zero.
5. Add 100 to the balance of Ada's account.
6. Since step 11.28, record `points_earned` in the audit log, with whoever
   awarded the points, Ada's email, and the amount (D57, D58).
7. Commit. The database checks at commit that the entries sum to zero.

`accounts`, with the new row

| id | program_id | kind | wallet_id | balance |
| --- | --- | --- | --- | --- |
| 1 | 1 | issuance | — | — |
| 2 | 1 | redemption | — | — |
| 3 | 1 | member | 1 | 100 |

`transactions`

| id | type | idempotency_key | reverses_id |
| --- | --- | --- | --- |
| 1 | earn | order-42 | — |

`entries`

| id | transaction_id | account_id | amount |
| --- | --- | --- | --- |
| 1 | 1 | 1 (issuance) | −100 |
| 2 | 1 | 3 (Ada) | +100 |

The issuance account now has a balance of −100, the sum of its entries: the
program owes 100 points to its members.

```mermaid
sequenceDiagram
  participant P as Partner
  participant API
  participant L as Ledger
  participant DB as PostgreSQL
  P->>API: POST earn, 100 DEMO, Idempotency-Key order-42
  API->>L: earn(wallet, program, 100, key)
  L->>DB: BEGIN
  L->>DB: open Ada's account if missing
  L->>DB: INSERT transaction and its two entries
  L->>DB: UPDATE balance = balance + 100
  L->>DB: COMMIT, entries checked to sum to zero
  API-->>P: 201 Created
```

## Step 3. Retry the same request

Implemented in the domain since step 6.8. The partner's network fails before it
reads the answer, so it sends the same request with the same key, `order-42`.

1. The key already exists in `transactions`, with the same fingerprint.
2. Nothing is inserted or updated, and the partner gets the original `201`
   response.

Ada still has 100 points, not 200. If the partner reused `order-42` for a
different request, such as 50 points, the fingerprint would differ and the
answer would be `422 idempotency_key_reused`.

A redemption retried after a timeout works the same way, as step 11.40 tests in
the store, under concurrency, and through the API. The retry's answer depends
on what happened to the attempt that timed out:

- **It committed:** an exact retry gets the original redemption, and a retry
  with another amount gets `422 idempotency_key_reused`, with the balance
  unchanged.
- **It rolled back,** for example for an insufficient balance: nothing was
  stored, so the key is still free and the retry runs as a new request, even
  with another amount.

## Step 4. Redeem 30 points

Implemented in the domain since step 6.9, as `Ledger.redeem_points/4`. Ada
spends 30 DEMO on a discount.

1. Insert the transaction and two entries: −30 from Ada's account, +30 into
   `redemption`.
2. Subtract 30 from Ada's balance with one conditional update:
   `UPDATE accounts SET balance = balance - 30 WHERE id = 3 AND balance >= 30`.
3. One row updated: commit. No row updated: the balance was too low, so
   everything rolls back and the answer is "insufficient balance".

`accounts`, Ada's row: balance `100 → 70`.

`transactions`, new row

| id | type | idempotency_key | reverses_id |
| --- | --- | --- | --- |
| 2 | redeem | discount-7 | — |

`entries`, new rows

| id | transaction_id | account_id | amount |
| --- | --- | --- | --- |
| 3 | 2 | 3 (Ada) | −30 |
| 4 | 2 | 2 (redemption) | +30 |

## Step 5. Two redemptions at the same time

Verified against PostgreSQL in step 6.11, with eight concurrent redemptions
in `LedgerStoreConcurrencyTest`. Ada has 70 points, and two redemptions of 50
arrive at the same moment.

1. Both insert their transaction and entries.
2. Both try the conditional update. PostgreSQL locks Ada's account row, so the
   second waits for the first.
3. The first commits: balance 20.
4. The second re-evaluates its condition, `20 >= 50` is false, no row is
   updated, and it rolls back: its transaction and entries are never stored.

The balance can never become negative, and the database's check on
`accounts.balance` would reject it anyway.

```mermaid
sequenceDiagram
  participant A as Redemption A
  participant DB as Ada's account
  participant B as Redemption B
  A->>DB: UPDATE ... WHERE balance >= 50, locks the row
  B->>DB: UPDATE ... WHERE balance >= 50, waits
  A->>DB: COMMIT, balance 20
  DB-->>B: re-checks 20 >= 50: no row updated
  B->>B: ROLLBACK, insufficient balance
```

## Step 6. Reverse the redemption

Implemented in the domain since step 6.10, as `Ledger.reverse_transaction/3`.
The discount was not delivered, so the partner reverses transaction 2 with the
reason `reward_not_delivered`, one of the codes of the `reversal_reasons`
catalog.

1. Insert a reversal transaction that points to transaction 2 in
   `reverses_id`, with its reason.
2. Insert the original entries with opposite signs: +30 into Ada's account, −30
   from `redemption`.
3. Add 30 to Ada's balance: `70 → 100`.

Transaction 2 and its entries stay as they were. A second reversal of
transaction 2 is rejected as already reversed, thanks to the unique index on
`reverses_id`, and a reversal cannot itself be reversed.

`transactions`, new row

| id | type | idempotency_key | reverses_id | reason |
| --- | --- | --- | --- | --- |
| 3 | reversal | undo-discount-7 | 2 | reward_not_delivered |

`entries`, new rows

| id | transaction_id | account_id | amount |
| --- | --- | --- | --- |
| 5 | 3 | 3 (Ada) | +30 |
| 6 | 3 | 2 (redemption) | −30 |

Reversing the earn of step 2 would need 100 points in Ada's account. If she had
already spent them, the conditional update would find too little balance, and
the reversal would be rejected.

## Step 7. Query balances and history

Implemented since steps 6.13 and 6.14, in `GET /api/v1/wallets/:id` and
`GET /api/v1/wallets/:id/transactions`. A client reads Ada's wallet.

- **Balances:** the wallet's accounts, one per program, each with its stored
  balance: DEMO 100.
- **History:** the transactions whose entries touch Ada's accounts, newest
  first: the reversal, the redemption, and the earn.

Nothing is written.

## Step 8. Reconcile

Implemented in the domain since step 6.12, as `Ledger.reconcile/0`. An
operator checks the whole ledger, and the answer here is `{:ok, []}`.

| Check | Result for this example |
| --- | --- |
| Each transaction's entries sum to zero per currency | 1: −100 + 100; 2: −30 + 30; 3: +30 − 30 |
| Each member balance equals the sum of its entries | Ada: 100 − 30 + 30 = 100 |

Two more facts follow without a query: no member balance is negative, because
the database rejects it, and all the entries of a currency sum to zero, because
every transaction does: issuance −100, redemption 0, Ada +100.

If someone set Ada's balance to 500 by hand, the answer would be one
`balance_mismatch` for her account, expected 100, actual 500. The check
reports discrepancies and never corrects anything.

## Who enforces each rule

| Rule | Checked first by | Guaranteed by the database with |
| --- | --- | --- |
| Entries sum to zero per currency | `Transaction.record_changeset/1` | Deferred triggers, at commit |
| Transactions and entries never change | No operation updates them | Triggers that reject update, delete, and truncate, and entries added to a committed transaction |
| A member balance never goes negative | The conditional update | Check `accounts_balance_not_negative` |
| A request is applied once | The idempotency key and fingerprint | Unique index on `idempotency_key` |
| A transaction is reversed once | `unique_constraint(:reverses_id)` | Unique index on `reverses_id` |
| One member account per wallet and program | Opening the account with `ON CONFLICT DO NOTHING` | Partial unique index |

[The data model](DATA_MODEL.md#ledger-invariants) lists every invariant, and
[the decisions](DECISIONS.md) D24 to D29 explain them.
