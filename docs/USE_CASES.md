# Use cases

This document defines the actors and the use cases of the loyalty domain, the
ledger entries each one produces, and the order in which the roadmap implements
them. It describes intended behavior: only the use cases marked as implemented
exist today. [The roadmap](REQUIREMENTS.md) holds the steps, and
[the design decisions](DECISIONS.md) the reasoning once each step decides it.
[The ledger walkthrough](LEDGER_WALKTHROUGH.md) follows one member through
them, table by table. [The printable use cases](use-cases/use_cases.md)
describe, one document per context, what each facade offers its clients.

## Domain overview

- A **partner** is a company that uses the platform through its API, such as an
  airline or a retailer.
- A **program** is a loyalty program of a partner, with its own rules and its
  own **currency** of points, whose code is unique on the platform (D45). A
  partner can have several programs. Points of different programs are never
  added together.
- A **member** is a person, global to the platform. Several partners can award
  points to the same member, and each partner identifies the member by its own
  customer reference.
- A member has one **wallet**, which holds one **account** per program. The
  account is what has a balance, and it opens on the member's first movement in
  that program.
- Each program has **system accounts**, such as issuance and redemption, that
  represent the outside of the ledger. Their balances may be negative: the
  issuance account of a program measures the points it owes its members.

## Ledger conventions

- A **transaction** is one business operation, such as an earn. It has a type,
  a public id, an idempotency key, and one or more **entries**.
- An **entry** moves a signed amount of one currency into or out of one
  account. The entries of a transaction sum to zero per currency.
- Transactions and entries are immutable. A mistake is corrected with a
  compensating transaction, never by editing or deleting.
- A member account never has a negative balance. System accounts may.
- Every operation that moves points requires an idempotency key: a retry with
  the same key applies the movement at most once (D28). It is a rule of each operation,
  not a use case of its own.
- An operation either records its transaction with all its entries or changes
  nothing.

Points always move from one account to another. The diagram shows, for the
program `acme`, which accounts each use case moves points between; a dashed
arrow is a reversal, which moves them back without deleting anything.

```mermaid
flowchart LR
  Issuance[("program:acme:issuance<br/>system")]
  Wallet[("wallet:ada:acme<br/>member account")]
  Redemption[("program:acme:redemption<br/>system")]
  Expiration[("program:acme:expiration<br/>system")]

  Issuance -- "1. Earn 100" --> Wallet
  Wallet -- "3. Redeem 30" --> Redemption
  Wallet -- "9. Expire 20" --> Expiration
  Wallet -. "4. Reverse an earn" .-> Issuance
  Redemption -. "4. Reverse a redemption" .-> Wallet
```

The issuance account's balance becomes negative as points are earned: it
measures the points the program owes its members.

The examples below use the program `acme`, whose currency is `ACME`, and the
member account `wallet:ada:acme`.

## Actors

An actor is a role played toward the platform, not a domain entity. Partners
and members are also entities, with their own tables, while operators and the
system are not. One person can play several roles.

| Actor | Who | Reaches the platform through |
| --- | --- | --- |
| Partner | A company that runs loyalty programs, through its systems and its staff | Its systems use the API with an API key from section 7; its staff use the partner section of the web app |
| Member | A person who earns and spends points | Usually the partner's own app, which calls the API on the member's behalf; the wallet section of the web app from section 9 |
| Operator | Platform staff: support and finance | The operator section of the web app |
| System | Scheduled and background jobs | Supervised processes |

The diagram shows which actor starts each use case of section 6 and the
registration of section 5.

```mermaid
flowchart LR
  Partner([Partner])
  Member([Member])
  Operator([Operator])
  System([System])

  subgraph Engine[Loyalty Engine]
    UC0((0. Register a member))
    UC1((1. Earn points))
    UC2((2. Query balances and history))
    UC3((3. Redeem points))
    UC4((4. Reverse a transaction))
    UC5((5. Reconcile the ledger))
  end

  Partner --> UC0 & UC1 & UC2 & UC3 & UC4
  Member --> UC2 & UC3
  Operator --> UC4 & UC5
  System --> UC5
```

When a member redeems through a partner's app, the member decides and the
partner calls the API. Members sign in to the platform from section 9.

## Clients

The web client lives in [the client repository](https://github.com/tolbier/loyalty-engine-web).
As planned in section 7, it is one app with a section per role, behind one
sign-in: a user sees the sections their roles allow. This replaces the
separate app and sign-in per audience planned in step 6.1.

| Section | Serves | Use cases | Starts with |
| --- | --- | --- | --- |
| Partner | Partner staff | 1 to 4, 6 to 8 | Section 6, as the demo partner without sign-in; sign-in from section 7 |
| Operator | Operators | 5, 6, 11 | Section 7, when there are partners and programs to manage |
| Wallet | Members | 2, 10, 12 | Section 9 |

The current client of members and wallets grows into the partner section.

Until section 7 adds partners and authentication, the API acts on behalf of a
single demo partner with one demo program, and its endpoints are public.

## Use cases in implementation order

The order follows the domain knowledge each use case adds, core first. Use
cases 1 to 5 build the core ledger with the demo program; the rest extend it.

| # | Use case | Actor | Domain concept it adds | Roadmap |
| --- | --- | --- | --- | --- |
| 0 | Register a member | Client | Member and wallet | Section 5, implemented |
| 1 | Earn points | Partner | Double entry, issuance account, points as a liability | 6.2 to 6.8, 6.13; implemented |
| 2 | Query balances and history | Member, partner | Balance as a result of the entries | 6.2, 6.13, 6.14; implemented |
| 3 | Redeem points | Partner, member | Non-negative balance, concurrency, double spending | 6.5, 6.9, 6.11, 6.13; implemented and verified under concurrency |
| 4 | Reverse a transaction | Partner, operator | Immutability and compensating transactions | 6.10, 6.13; implemented |
| 5 | Reconcile the ledger | Operator, system | Invariants of the whole ledger | 6.12, 7.20; implemented |
| 6 | Serve several partners and programs | Partner | Multi-tenancy, API keys, customer references | Section 7 |
| 7 | Notify a partner of movements | System | Delivery guarantees, retries, signatures | Section 8 |
| 8 | Import operations in bulk | Partner, operator | Ordered, resumable processing of many operations | Section 10 |
| 9 | Expire points | System | Time-based rules, scheduled jobs | Section 13 |
| 10 | Exchange points between programs | Member | Several currencies in one transaction, rates | 14.1, 14.2 |
| 11 | Settle exchanges between programs | Operator, system | Settlement and its reconciliation | 14.3 |
| 12 | Follow movements in real time | Member client | Events published after commit | Section 12 |

### 0. Register a member

Implemented in section 5. A client registers a member with a name and an
email; the member's wallet opens in the same transaction. The wallet holds no
accounts until the member's first movement. No ledger entries.

### 1. Earn points

A partner awards points to a member in one of its programs, usually for a
purchase.

- **Input:** the member's wallet, the program, identified by its currency, a
  positive integer amount, an optional external reference, such as an order or
  receipt id, and an idempotency key (D28).
- **Flow:** open the member account of the program if it does not exist, then
  record the transaction and its entries.
- **Rules:** the amount is a positive integer. The external reference is
  stored for the partner's own reconciliation and does not replace the
  idempotency key.
- **Errors:** invalid amount, including one above the cap of D36, unknown
  wallet, unknown program, and an idempotency key reused with a different
  request.
- **Entries:**

  | Account | Currency | Amount |
  | --- | --- | --- |
  | `program:acme:issuance` | ACME | −100 |
  | `wallet:ada:acme` | ACME | +100 |

### 2. Query balances and history

A member or a partner reads a wallet's balance per program and its transaction
history, newest first and paginated.

- **Rules:** the balance of an account always equals the sum of its entries,
  whatever balance strategy step 6.2 chooses. No operation edits a balance
  directly. Section 7 restricts a partner to its own programs.
- **Errors:** unknown wallet.
- **Entries:** none.

### 3. Redeem points

A member spends points of one program, through the partner, for a reward or a
discount.

- **Input:** the wallet, the program, a positive integer amount, an optional
  external reference, and an idempotency key.
- **Rules:** the redemption is rejected if the account's balance is lower than
  the amount. Concurrent redemptions on the same account never make its balance
  negative.
- **Errors:** invalid amount, including one above the cap of D36, unknown
  wallet or program, insufficient balance, and a reused idempotency key with a
  different request.
- **Entries:**

  | Account | Currency | Amount |
  | --- | --- | --- |
  | `wallet:ada:acme` | ACME | −30 |
  | `program:acme:redemption` | ACME | +30 |

### 4. Reverse a transaction

A partner or an operator cancels an earn or a redemption, for example because
the purchase was refunded or the reward was not delivered.

- **Input:** the public id of the original transaction, a reason from the
  catalog of reversal reasons, such as `refund` or `reward_not_delivered`, an
  optional external reference, and an idempotency key.
- **Flow:** record a compensating transaction, linked to the original, whose
  entries are the original entries with opposite signs.
- **Rules:** the original transaction is never edited or deleted. A
  transaction is reversed at most once, and a reversal is not reversible.
  Reversing an earn is rejected when the member account no longer has enough
  balance, because its points were already redeemed: the balance never becomes
  negative.
- **Errors:** unknown transaction, unknown reason, already reversed, not
  reversible, insufficient balance, and a reused idempotency key with a
  different request.
- **Entries:** reversing the earn of use case 1:

  | Account | Currency | Amount |
  | --- | --- | --- |
  | `wallet:ada:acme` | ACME | −100 |
  | `program:acme:issuance` | ACME | +100 |

### 5. Reconcile the ledger

An operator or a scheduled job checks that the ledger is consistent.

Implemented in the domain in step 6.12 as `Ledger.reconcile/0` (D34).

- **Checks:** the entries of every transaction sum to zero per currency, and
  every member balance equals the sum of its entries. No member account can be
  negative, because the database rejects it.
- **Result:** the list of discrepancies found, empty when the ledger
  reconciles.
- **Entries:** none. The check never corrects the ledger.

### 6. Serve several partners and programs

Partners and their programs become data: each partner authenticates with its
API keys, and every operation is scoped to the partner's own programs.

- **Rules:** a partner reaches only its programs, their system accounts, and
  the member accounts of those programs. A partner links its customer reference
  to a global member, so two partners can award points to the same wallet.
  A partner sees only the customer reference and the name it gave and the email
  it enrolled the member with, never other partners' data (D42, D46).
- **Errors:** missing or invalid API key, and a program of another partner.
- **Entries:** those of use cases 1 to 4, in the partner's programs.

### 7. Notify a partner of movements

The system sends a signed webhook to the partner after each committed
transaction in its programs.

- **Rules:** a delivery is enqueued in the same database transaction as the
  movement, so a failed operation notifies nothing. Deliveries are retried until
  they succeed or exhaust their policy, at least once, and the partner can
  verify the signature and discard duplicates.
- **Entries:** none.

### 8. Import operations in bulk

A partner uploads a file with its customers and the operations on them, and
the system applies it in the background (D68).
[The imports walkthrough](IMPORTS_WALKTHROUGH.md) follows a file step by step.

- **Input:** a JSON Lines file: first the customers, each with the partner's
  reference, a name, and an email, then the earns and redemptions, each with a
  customer reference and the partner's own operation id.
- **Flow:** the file is accepted whole or rejected whole. Each unknown customer
  is enrolled and each known one renamed, then each operation is applied as use
  case 1 or 3. When all the rows have an outcome, the partner is notified once.
- **Rules:** no operation is applied before the customers of its file. A row
  that fails does not stop the others, and a file uploaded again applies no
  operation twice.
- **Errors:** of a row, an email other than the known customer's, a customer
  who is neither enrolled nor enrolled by the file, and the errors of use cases
  0, 1, and 3.
- **Entries:** those of use cases 1 and 3.

### 9. Expire points

The system removes points that a program's rules consider expired.

- **Rules:** step 13.1 decides the expiration rule, per earned lot, oldest
  first, or global after a period without activity. Expiration only removes
  available balance and never makes it negative.
- **Entries:**

  | Account | Currency | Amount |
  | --- | --- | --- |
  | `wallet:ada:acme` | ACME | −20 |
  | `program:acme:expiration` | ACME | +20 |

### 10. Exchange points between programs

A member converts points of one program into points of another, at a rate the
programs agree on.

- **Input:** the wallet, the source and target programs, the source amount,
  and an idempotency key.
- **Rules:** both programs accept the exchange and step 14.1 decides the
  source of the rate. The source account needs enough balance. Both movements
  belong to one transaction, and each currency sums to zero.
- **Errors:** insufficient balance, no rate between the programs, and the same
  program as source and target.
- **Entries:** 100 ACME into 50 BETA:

  | Account | Currency | Amount |
  | --- | --- | --- |
  | `wallet:ada:acme` | ACME | −100 |
  | `program:acme:redemption` | ACME | +100 |
  | `program:beta:issuance` | BETA | −50 |
  | `wallet:ada:beta` | BETA | +50 |

### 11. Settle exchanges between programs

The source program owes the target program for the points the target issued in
exchanges. An operator or a scheduled job records what each program owes and
reconciles it.

- **Rules:** settlement is recorded in the ledger in a settlement currency,
  such as EUR, without real payments. Each settlement reconciles with the
  exchanges it covers.
- **Entries:** step 14.3 decides them.

### 12. Follow movements in real time

A member's client subscribes to the movements of a wallet and receives each
confirmed transaction.

- **Rules:** events are published only after the transaction commits, and a
  client recovers missed movements from the history of use case 2.
- **Entries:** none.

## Decisions for the model

These answers bound the model that step 6.2 decides:

- **Partners and programs:** the model supports several partners and programs
  from the start. Section 6 runs with one demo program, and section 7 adds the
  management of partners.
- **Wallets:** a member has one wallet, with one account per program. The API
  of step 5.6 lists a member's wallets; step 6.2 decides whether it keeps that
  shape.
- **Members:** members are global to the platform, and partners refer to them
  by their own customer references.
- **Reversals:** a reversal is a compensating transaction, and reversing an
  earn whose points were already spent is rejected.
- **External reference:** an earn or a redemption can carry the partner's
  optional reference, which is not an idempotency key.
- **Expiration:** described by earned lot or global; step 13.1 decides. The
  model of section 6 must not prevent expiration per lot.
