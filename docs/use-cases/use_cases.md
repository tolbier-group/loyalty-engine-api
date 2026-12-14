# Use cases by context

The printable use cases of each context: what its facade offers its clients,
who calls it and through which endpoint or context, what each use case checks,
changes, and answers. It starts with `Members`, and later steps add the other
contexts. Its A4 print is [`use_cases.pdf`](use_cases.pdf).

[The domain's use cases](../USE_CASES.md) follow the business across
contexts, in the roadmap's order; this document follows the code, context by
context. [The printable data model](../data-model/data_model.md) describes the
tables each use case touches.

## How to read it

Each context opens with a diagram of its actors and use cases and a summary
table. Each use case then has:

- **Actor**: who starts it. Besides people's roles, partner, operator, and
  member, an actor can be another context, through its facade, or a system
  actor of a job or task, such as the seed.
- **Entry points**: the HTTP endpoints and the modules of other contexts that
  call it.
- **Facade** and **Module**: the facade's functions and the use case module
  behind them, under `LoyaltyEngine`.
- **Ports**: the context's ports that the use case calls, each with the
  adapter functions that implement the callbacks it calls.
- **Trigger**, **Input**, and **Output**: what starts it, what it takes, with
  its rules, and what it gives back, from the facade and from the API.
- **Preconditions**, then a sequence diagram of its main flow, from the actor
  to the database.
- **Main flow**, **Alternative flows and errors**, and
  **Postconditions**.
- **Example**: a request or an answer of the members endpoints.
- **Tables** and **Other contexts**: what it reads or writes, and what it asks
  of or gives other contexts.

Each use case is one use case module of the context, with every facade
function that module serves; its print starts a new page and takes two pages
at most. The comments are of two kinds, as in the data model:

- **Review**: something that may cause problems and deserves a decision.
- **Note**: a limitation or a detail worth knowing.

The test suite checks that every module, function, and endpoint in code here
exists, that every public function of each documented facade belongs to a use
case, that every use case module is exactly one use case, and that each use
case's module calls the port callbacks it lists, each implemented by its
adapter, with every callback of the context's ports in a use case and in its
table.

## Members

The `Members` context owns the members, global to the platform, and the
partners' enrolments of them (D46). A partner sees its members only through
its enrolments, with the customer reference and name it gave, and the member's
email. An operator sees every member with all their enrolments (D49).

Its facade is `LoyaltyEngine.Members`. It depends on `Ledger`, to open wallets,
on `Partners`, to name the partner, and on `Audit`, to record its changes;
none calls it back. Each function that changes state takes its actor, a
`LoyaltyEngine.Audit.Actor`, and records the change in the audit log in the
same transaction (D74). The stores
implement three ports, one per client (D46): `Members.Ports.MemberEnroller`,
`Members.Ports.MemberDirectory`, and `Members.Ports.MemberCatalog`, all in
`Members.Adapters.Ecto.MemberStore`, and `Members.Ports.EnrolmentNotifier`, in
`Members.Adapters.Swoosh.EnrolmentMailer`.

Every partner route acts for one partner: its user's, its API key's, or the
one an operator names in `X-Partner-Id`; any other caller answers `403`
`partner_user_required` (D72). The partner's public id reaches the facade as
its first argument.

```mermaid
flowchart LR
  Partner[Partner]
  Operator[Operator]
  Imports[Imports]
  Identity[Identity]
  Ledger[Ledger]
  Seed[Seed]
  Readers[Transactions API, Webhooks]

  subgraph Members[Members]
    MEM1([MEM-1 Enrol a customer])
    MEM2([MEM-2 Rename a customer])
    MEM3([MEM-3 List the partner's members])
    MEM4([MEM-4 Fetch a partner's member])
    MEM5([MEM-5 Browse every member])
    MEM6([MEM-6 Find the member of an email])
  end

  Partner --> MEM1 & MEM3 & MEM4 & MEM5
  Operator --> MEM5
  Imports --> MEM1 & MEM2 & MEM4
  Seed --> MEM1
  Readers --> MEM4
  Ledger --> MEM5
  Identity --> MEM6
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| MEM-1 Enrol a customer | Partner, Imports, the seed | `POST /api/v1/members`, an import's customer, the seed | `EnrolMember` |
| MEM-2 Rename a customer | Imports | An import's known customer | `RenameMember` |
| MEM-3 List the partner's members | Partner | `GET /api/v1/members` | `ListMembers` |
| MEM-4 Fetch a partner's member | Partner, Imports, Webhooks | `GET /api/v1/members/:id`, wallets, transactions, imports, webhooks | `FetchMember` |
| MEM-5 Browse every member | Operator; a partner, for its own count; Ledger | `GET /api/v1/operator/members`, activity, partners, summary, a movement's audit entry | `BrowseMembers` |
| MEM-6 Find the member of an email | Identity | Sign-in links, sign-in, email verification | `FindMemberByEmail` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Members.UseCases.*`, a port within `Members.Ports.*`, and an adapter within
`Members.Adapters.*`. A blank cell repeats the one above.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| MEM-1 | `EnrolMember.call/4` | `MemberEnroller` | `Ecto.MemberStore.link_member/1` |
| | | `MemberEnroller` | `Ecto.MemberStore.enrol/2` |
| | | `EnrolmentNotifier` | `Swoosh.EnrolmentMailer.notify/2` |
| MEM-2 | `RenameMember.call/3` | `MemberEnroller` | `Ecto.MemberStore.rename/1` |
| MEM-3 | `ListMembers.call/2` | `MemberDirectory` | `Ecto.MemberStore.list_enrolments/2` |
| MEM-4 | `FetchMember.call/2` | `MemberDirectory` | `Ecto.MemberStore.fetch_enrolment/2` |
| | `FetchMember.by_reference/2` | `MemberDirectory` | `Ecto.MemberStore.fetch_enrolment_by_reference/2` |
| | `FetchMember.many/2` | `MemberDirectory` | `Ecto.MemberStore.list_enrolments_of/2` |
| MEM-5 | `BrowseMembers.list/2` | `MemberCatalog` | `Ecto.MemberStore.list_members/2` |
| | `BrowseMembers.fetch/1` | `MemberCatalog` | `Ecto.MemberStore.fetch_member/1` |
| | `BrowseMembers.count_by_partners/1` | `MemberCatalog` | `Ecto.MemberStore.count_by_partners/1` |
| | `BrowseMembers.count/0` | `MemberCatalog` | `Ecto.MemberStore.count_members/0` |
| MEM-6 | `FindMemberByEmail.call/1` | `MemberCatalog` | `Ecto.MemberStore.fetch_member_by_email/1` |

### MEM-1. Enrol a customer

A partner enrols one of its customers, with its own reference, a name, and an
email. The customer becomes a member of the platform, or is linked to the
member who already has that email.

- **Actor:** a partner, through its systems or its staff; Imports, for each
  customer of a partner's file that the partner has not enrolled, as the
  actor of its upload; the seed, as the system actor `seed`.
- **Entry points:** `POST /api/v1/members`, in
  `LoyaltyEngineApi.Members.Controller`; `Imports.UseCases.ApplyCustomer`,
  without a notice; the fake members' seed, `Release.seed_members/2` and
  `mix loyalty_engine.seed_members`, without a notice.
- **Facade:** `Members.enrol/4`.
- **Module:** `Members.UseCases.EnrolMember`.
- **Ports:** `MemberEnroller`, in `Ecto.MemberStore.link_member/1` and
  `Ecto.MemberStore.enrol/2`; `EnrolmentNotifier`, in
  `Swoosh.EnrolmentMailer.notify/2`.
- **Trigger:** a partner's system or staff sends a new customer, or an
  import's customer row has a reference the partner does not use yet.
- **Input:** the partner's public id; `customerReference`, `name`, and
  `email`, required strings, trimmed: the reference and the name of at most
  100 code points, the email of the form `local@domain.tld`; the actor, the
  request's user or API key from `Auth`; and the option `notify`, `true` but
  for imports and the seed.
- **Output:** the facade gives `{:ok, enrolment}`, a `Members.Enrolment` with
  its `Members.Member`. The API answers `201` with the `members` resource,
  its `Location`, and the member's wallets, with their accounts, in
  `included`.
- **Preconditions:** the partner exists.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL
  participant E as Mailer

  C->>A: POST /api/v1/members
  A->>M: enrol(partner_id, attrs, actor)
  M->>DB: begin
  M->>M: validate the enrolment
  M->>DB: insert the member, or nothing on its email
  alt a new member
    M->>L: open_wallet(member_id)
    L->>DB: insert the wallet
  end
  M->>DB: insert the enrolment
  M->>DB: insert the audit entry
  M->>DB: commit
  M-->>E: notice to the customer, after the commit
  A-->>C: 201, the member and their wallets
```

**Main flow:**

1. The API parses the members document: `customerReference`, `name`, and
   `email`. A missing attribute is required in the next step.
2. The use case runs in one transaction, through `Audit.record_with/4`,
   which joins the caller's transaction, such as an import's row:
   1. it finds the partner, for its name;
   2. `Members.Enrolment.enrolment_changeset/2` trims the three values and
      validates them: all are required, the reference and the name have at
      most 100 code points, and the email has a basic `local@domain.tld`
      format;
   3. it links the member whose email matches, without regard to case, or
      creates one with that email;
   4. for a new member, it opens their wallet through `Ledger.open_wallet/1`;
   5. it stores the enrolment, with the partner's public id, the member, the
      reference, and the name;
   6. it records the actor's `member_enrolled` in the audit log, for the
      partner and the member, with the member's email and the reference
      (D74).
3. After the outermost commit, the customer gets a plain-text email naming
   the partner and the reference.
4. The API answers `201`, with the member's path in `Location`, the
   enrolment, and the member's wallets.

**Alternative flows and errors:**

- **Invalid values:** `{:error, {:invalid, errors}}`, one code per field:
  `required`, `too_long`, or `invalid_format`. The API answers `422` with one
  error per attribute.
- **Reference taken:** the partner already uses the reference for another
  customer: `customer_reference_taken`, `422` on `customerReference` with the
  code `taken`.
- **Already enrolled:** the partner already enrolled the member of that email:
  `already_enrolled`, `422` on `email` with the code `taken`.
- **An id from the client:** a document with an `id` answers `403`
  `client_generated_id`; the server generates member ids.
- **No partner:** `partner_not_found`; and a new member that already has a
  wallet: `wallet_exists`. The API answers `500` to both, since its scope
  always names an existing partner and a new member cannot have a wallet.
- **A failed notice** is only logged: the enrolment stays.
- **A rejected enrolment** records nothing in the audit log.
- **No notice** with `notify: false`, as imports and the seed pass.
- **The same new email at once:** two enrolments of a new email link the same
  member: the second insert waits on the unique email index, then reads the
  first's member and opens no wallet.

**Postconditions:**

- The member exists with the email of their first enrolment, in the case it
  was given; it never changes.
- Every member has exactly one wallet, opened with them, without accounts until
  their first movement.
- The partner has one enrolment of the member, and its reference names only
  that customer.
- Nothing is stored if any step fails: no member, wallet, enrolment, audit
  entry, or notice.

**Example:**

```http
POST /api/v1/members
Authorization: Bearer <the partner's API key>
Content-Type: application/vnd.api+json

{"data": {"type": "members", "attributes": {
  "customerReference": "CUST-0042", "name": "Ada Lovelace",
  "email": "ada@example.com"}}}
```

```json
{"data": {
   "type": "members", "id": "8b0e5a1c-…",
   "attributes": {"customerReference": "CUST-0042",
     "name": "Ada Lovelace", "email": "ada@example.com"},
   "relationships": {"wallets": {
     "data": [{"type": "wallets", "id": "3f1c9d72-…"}],
     "links": {"related": "/api/v1/members/8b0e5a1c-…/wallets"}}},
   "links": {"self": "/api/v1/members/8b0e5a1c-…"}},
 "included": [{
   "type": "wallets", "id": "3f1c9d72-…",
   "relationships": {
     "member": {"data": {"type": "members", "id": "8b0e5a1c-…"}},
     "accounts": {"data": []}},
   "links": {"self": "/api/v1/wallets/3f1c9d72-…"}}]}
```

An email the partner already enrolled answers `422`:

```json
{"errors": [{
  "status": "422", "code": "taken", "title": "Invalid attribute",
  "detail": "...", "source": {"pointer": "/data/attributes/email"}}]}
```

**Tables and other contexts:**

- **Tables:** `members.members`, `members.enrolments`, `ledger.wallets`, and
  `audit.entries`.
- **Other contexts:** `Partners.fetch_partner/1` for the partner's name,
  `Ledger.open_wallet/1` for the wallet, `Audit.record_with/4` for the audit
  entry, and the shared mailer for the notice.
  The API reads the member's wallets with
  `Ledger.list_wallets_by_members/2` for its answer.

### MEM-2. Rename a customer

A partner's file changes the name it gives a customer it already enrolled.

- **Actor:** Imports, for a customer row whose reference the partner already
  uses, as the actor of its upload; no endpoint renames a customer, only a
  partner's file does.
- **Entry points:** `Imports.UseCases.ApplyCustomer`, after
  `Members.fetch_member_by_reference/2` finds the enrolment (MEM-4).
- **Facade:** `Members.rename/3`.
- **Module:** `Members.UseCases.RenameMember`.
- **Ports:** `MemberEnroller`, in `Ecto.MemberStore.rename/1`.
- **Trigger:** an import's customer row has a reference the partner already
  uses, with a name.
- **Input:** the enrolment, as MEM-4 fetched it; the new name: a required
  string, trimmed, of at most 100 code points; and the actor.
- **Output:** `{:ok, enrolment}` with the new name, or `{:error, {:invalid,
  errors}}`; the import counts the row as applied or failed.
- **Preconditions:** the caller holds the partner's enrolment; the use case
  does not check the partner again. Imports applies a name only when the
  row's email, if any, is the member's, without regard to case; otherwise the
  row fails with `email_mismatch`, and a blank name changes nothing.

```mermaid
sequenceDiagram
  participant I as Imports
  participant M as Members
  participant DB as PostgreSQL

  I->>M: fetch_member_by_reference(partner_id, reference)
  M->>DB: select the enrolment
  M-->>I: the enrolment
  I->>M: rename(enrolment, name, actor)
  M->>DB: begin
  M->>M: validate the name
  M->>DB: update the enrolment's name
  M->>DB: insert the audit entry
  M->>DB: commit
  M-->>I: the renamed enrolment
```

**Main flow:**

1. In one transaction, through `Audit.record_with/4`, which joins the
   import's row transaction:
   1. `Members.Enrolment.name_changeset/2` trims the name and validates it
      with the rules of an enrolment: required, at most 100 code points
      (D68);
   2. the store updates the enrolment's name;
   3. the use case records the actor's `member_renamed`, for the partner and
      the member, with the reference and both names, once for each renaming
      (D74).

**Alternative flows and errors:**

- **Invalid name:** `{:error, {:invalid, errors}}`, with `required` or
  `too_long`; the import's row fails with that code, and nothing is
  recorded.
- **The same name:** changes nothing and records nothing.

**Postconditions:**

- The enrolment has the new name; the reference, the member, and their email
  do not change.
- The audit log has one `member_renamed` entry more, committed with the new
  name.

**Tables and other contexts:**

- **Tables:** `members.enrolments`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4` for the audit entry.

### MEM-3. List the partner's members

A partner pages through the customers it enrolled.

- **Actor:** a partner.
- **Entry points:** `GET /api/v1/members`, with `page[number]` and
  `page[size]`.
- **Facade:** `Members.list_members/2`.
- **Module:** `Members.UseCases.ListMembers`.
- **Ports:** `MemberDirectory`, in `Ecto.MemberStore.list_enrolments/2`.
- **Trigger:** the partner's systems or its back office list its customers.
- **Input:** the partner's public id and the page: `page[number]`, from 1,
  and `page[size]`, from 1 to 100, 20 by default; `PAGE_DEFAULT_SIZE` and
  `PAGE_MAX_SIZE` configure both (D18).
- **Output:** a listing of `entries`, `Members.Enrolment` with their member,
  `total`, and `page`. The API answers `200` with the `members` resources, as
  in MEM-1, their wallets and accounts in `included`, the `first`, `prev`,
  `next`, and `last` links, and `meta.total`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/members
  A->>M: list_members(partner_id, page)
  M->>M: validate the page
  M->>DB: select a page of enrolments, with members
  M->>DB: count the enrolments
  M-->>A: the page and its total
  A->>L: list_wallets_by_members(partner_id, member_ids)
  L->>DB: select the wallets and accounts
  A-->>C: 200, the members and their wallets
```

**Main flow:**

1. `Infrastructure.Page.new/1` validates the page: a number from 1 and a size
   from 1 to the configured maximum, 20 items by default (D18).
2. The store reads a page of the partner's enrolments, each with its member,
   in the order of enrolment, and counts them all.
3. The API adds each member's wallets, with the partner's accounts, through
   `Ledger.list_wallets_by_members/2`, in one lookup, and answers `200` with
   the page, its total, and its links.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, and the API answers `400`.
- **A partner id that is not a UUID** has no members: an empty page.

**Postconditions:**

- Nothing changes.

**Example:** `GET /api/v1/members` with `page[number]=2` and
`page[size]=20`, of 45 members, answers:

```json
{
  "data": [{"type": "members", "id": "8b0e5a1c-…", "attributes": {}}],
  "included": [{"type": "wallets", "id": "3f1c9d72-…"}],
  "links": {
    "first": "/api/v1/members?page[number]=1&page[size]=20",
    "prev": "/api/v1/members?page[number]=1&page[size]=20",
    "next": "/api/v1/members?page[number]=3&page[size]=20",
    "last": "/api/v1/members?page[number]=3&page[size]=20"
  },
  "meta": {"total": 45}
}
```

Each resource is the one of MEM-1, shortened here.

**Tables and other contexts:**

- **Tables:** `members.enrolments`, `members.members`.
- **Other contexts:** the API reads the wallets from `Ledger`.

### MEM-4. Fetch a partner's member

A partner, or a context acting for it, reads the customers it enrolled: one by
the member's public id, one by its own reference, or several by public ids.

- **Actor:** a partner; Imports, Webhooks, and the partner's transactions,
  acting for a partner.
- **Entry points:**
  - `GET /api/v1/members/:id`, the member with their wallets and accounts;
  - `GET /api/v1/members/:member_id/wallets`, which first checks that the
    partner enrolled the member;
  - `GET /api/v1/transactions`, which includes the members its transactions
    lead to, as the partner enrolled them (D50);
  - `Imports.UseCases.ApplyCustomer` and `Imports.UseCases.ApplyOperation`,
    by the row's customer reference;
  - `Webhooks.UseCases.RecordMovement`, for the customer of a movement's
    event.
- **Facade:** `Members.fetch_member/2`, `Members.fetch_member_by_reference/2`,
  and `Members.list_members_by_ids/2`.
- **Module:** `Members.UseCases.FetchMember`.
- **Ports:** `MemberDirectory`, in `Ecto.MemberStore.fetch_enrolment/2`,
  `Ecto.MemberStore.fetch_enrolment_by_reference/2`, and
  `Ecto.MemberStore.list_enrolments_of/2`.
- **Trigger:** the partner opens one of its customers; an import's row
  names a customer reference; the partner lists its transactions; a movement
  raises a webhook event.
- **Input:** the partner's public id and the member's public id, the customer
  reference, or a list of members' public ids.
- **Output:** `{:ok, enrolment}`, a `Members.Enrolment` with its member, or
  `{:error, :not_found}`; for several, a list of enrolments. The API answers
  `200` with the `members` resource of MEM-1, or `404` `not_found`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Partner
  participant A as API
  participant M as Members
  participant L as Ledger
  participant DB as PostgreSQL

  C->>A: GET /api/v1/members/:id
  A->>M: fetch_member(partner_id, member_id)
  M->>DB: select the partner's enrolment, with the member
  alt enrolled
    M-->>A: the enrolment
    A->>L: list_wallets_by_members(partner_id, [member_id])
    L->>DB: select the wallets and accounts
    A-->>C: 200, the member and their wallets
  else not enrolled
    M-->>A: not_found
    A-->>C: 404
  end
```

By reference, from an import's row:

```mermaid
sequenceDiagram
  participant I as Imports
  participant M as Members
  participant DB as PostgreSQL

  I->>M: fetch_member_by_reference(partner_id, reference)
  M->>M: trim the reference
  M->>DB: select the partner's enrolment of the reference
  alt known customer
    M-->>I: the enrolment, with the member
    I->>M: rename(enrolment, name), MEM-2
  else unknown customer
    M-->>I: not_found
    I->>M: enrol(partner_id, attrs, notify: false), MEM-1
  end
```

**Main flow:**

1. The use case casts the partner's and the members' public ids; the
   reference is trimmed.
2. The store reads the partner's enrolment of each member, with the member.
   Several are returned in the order of enrolment.

**Alternative flows and errors:**

- **Not enrolled:** a member the partner did not enrol, an unknown one, or an
  id that is not a UUID is `{:error, :not_found}` when fetching one, and the
  API answers `404`, as if the member did not exist (D46).
- **Unknown reference:** `{:error, :not_found}`; Imports then enrols the
  customer (MEM-1), or fails an operation's row.
- **Several:** the members the partner did not enrol, and ids that are not
  UUIDs, are left out; none at all is an empty list.

**Postconditions:**

- Nothing changes.

**Example:** `GET /api/v1/members/:id` of a member the partner did not
enrol answers as for an unknown one:

```json
{"errors": [{"status": "404", "code": "not_found", "title": "Not Found"}]}
```

**Tables and other contexts:**

- **Tables:** `members.enrolments`, `members.members`.
- **Other contexts:** the API reads the wallets from `Ledger`.

### MEM-5. Browse every member

An operator finds any member and sees all their enrolments, across partners,
and the dashboards count the members of the platform and the customers of
each partner.

- **Actor:** an operator; a partner, only for its own count; Ledger, through
  a bridge, for the email of a movement's member.
- **Entry points:**
  - `GET /api/v1/operator/members`, with `filter[email]`, `filter[partner]`,
    `page[number]`, and `page[size]`, and `GET /api/v1/operator/members/:id`,
    in `LoyaltyEngineApi.Operator.Members.Controller`;
  - `GET /api/v1/activity`, the partner's `memberCount` (D50);
  - `GET /api/v1/operator/partners` and `GET /api/v1/operator/partners/:id`,
    each partner's `memberCount` (D49);
  - `GET /api/v1/operator/summary`, the platform's number of members (D53);
  - `Bridges.LedgerMembers`, which implements the ledger's
    `Ledger.Ports.MemberLookup` to name the member of a movement in its audit
    entry.
- **Facade:** `Members.list_all_members/2`, `Members.fetch_any_member/1`,
  `Members.count_enrolments_by_partners/1`, and `Members.count_members/0`.
- **Module:** `Members.UseCases.BrowseMembers`.
- **Ports:** `MemberCatalog`, in `Ecto.MemberStore.list_members/2`,
  `Ecto.MemberStore.fetch_member/1`, `Ecto.MemberStore.count_by_partners/1`, and
  `Ecto.MemberStore.count_members/0`.
- **Trigger:** an operator searches the members in the back office; the
  activity, the partners, and the summary dashboards show their counts.
- **Input:** the page, as in MEM-3, and the optional filter: `email`, a
  non-empty text, and `partner`, a partner's public id; a member's public id;
  a list of partners' public ids; or nothing, for the platform's count.
- **Output:** a listing of `Members.Member`, each with all their enrolments;
  one member; a map from each partner's public id to its count; or the number
  of members. The API answers `200` with the operator's `members` resources:
  the `email`, the `enrolments`, each with `partnerId`, `partnerName`,
  `customerReference`, and `name`, and the wallets with the accounts of every
  program in `included`.
- **Preconditions:** browsing needs an operator; any other user answers `403`
  `operator_required`, and an API key never reaches these routes (D49).
  Counting needs nothing: the partner's activity asks only for its own
  count.

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant M as Members
  participant P as Partners
  participant L as Ledger
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/members
  A->>M: list_all_members(page, filter)
  M->>M: validate the page
  M->>DB: select a page of members, with enrolments
  M->>DB: count the members
  M-->>A: the page and its total
  A->>P: list_partners_by_ids(partner_ids)
  A->>L: list_wallets_in_every_program(member_ids)
  A-->>O: 200, the members, enrolments, and wallets
```

**Main flow:**

1. The use case validates the page, as in MEM-3.
2. The store reads a page of the members the filter keeps, in the order of
   creation, each with all their enrolments in the order of enrolment, and
   counts them:
   - `filter[email]` keeps the members whose email contains the text, in any
     case; `%`, `_`, and `\` match themselves (D54);
   - `filter[partner]` keeps those the partner enrolled, each still with all
     their enrolments.
3. The API adds the partners' names, through `Partners.list_partners_by_ids/1`,
   and the wallets with the accounts of every program, through
   `Ledger.list_wallets_in_every_program/1`. The pagination links keep the
   filters.
4. Fetching one member reads them by public id, with all their enrolments.
5. Counting, the store counts the enrolments of each given partner in one
   grouped query, and the use case gives `0` to a partner without any; or
   the store counts the members, each once, however many partners enrolled
   them.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`, `400`. An empty filter, or another
  filter or parameter, answers `400` `bad_request` (D17).
- **A partner that is not a UUID** keeps no member: an empty page, not an
  error, as in the audit log (D57).
- **Unknown member,** or an id that is not a UUID: `{:error, :not_found}`,
  `404`.
- **Unknown partners** count `0`: counting has no error.

**Postconditions:**

- Nothing changes.

**Example:** a member of the operator's view, enrolled by two partners:

```json
{
  "type": "members",
  "id": "8b0e5a1c-…",
  "attributes": {
    "email": "ada@example.com",
    "enrolments": [
      {"partnerId": "5d2a…", "partnerName": "Coffee Club",
       "customerReference": "CUST-0042", "name": "Ada Lovelace"},
      {"partnerId": "9c41…", "partnerName": "Book Nook",
       "customerReference": "B-17", "name": "Ada L."}
    ]
  },
  "relationships": {
    "wallets": {"data": [{"type": "wallets", "id": "3f1c9d72-…"}]}
  },
  "links": {"self": "/api/v1/operator/members/8b0e5a1c-…"}
}
```

**Tables and other contexts:**

- **Tables:** `members.members`, `members.enrolments`.
- **Other contexts:** the API reads the partners' names from `Partners` and
  the wallets from `Ledger`.

- **Note.** Without an index for substrings, the email filter scans the
  members; a trigram index can serve it when the platform grows (D54).
- **Review.** `Bridges.LedgerMembers` calls `Members.fetch_any_member/1`, the
  operator's view, to name the member of an earn, a redemption, or a reversal
  in its audit entry (D74). It reads only that member, by the public id of
  the wallet the movement touched, and the email goes only to the audit log,
  but it reads outside the partner's scope: `Members.list_members_by_ids/2`
  would keep it within, if the partner always enrolled the member of a wallet
  it moves.

### MEM-6. Find the member of an email

`Identity` finds the member of an email, so the person can sign in as that
member (D67).

- **Actor:** Identity, through the bridge
  `Bridges.MemberIdentities`, which implements its port
  `Identity.Ports.MemberLookup`: `Members` depends on `Identity` through
  `Partners`, so `Identity` cannot call `Members` itself.
- **Entry points:** `Identity.UseCases.RequestSignInLink`, for
  `POST /api/v1/sign-in-links`, which registers a user for an email that has
  a member but no user; `Identity.UseCases.LinkMember`, when signing in,
  `POST /api/v1/sessions`, and when verifying an email,
  `POST /api/v1/email-verifications`.
- **Facade:** `Members.fetch_member_by_email/1`.
- **Module:** `Members.UseCases.FindMemberByEmail`.
- **Ports:** `MemberCatalog`, in `Ecto.MemberStore.fetch_member_by_email/1`.
- **Trigger:** a person asks for a sign-in link, signs in, or verifies their
  email.
- **Input:** the email, which matches without regard to case.
- **Output:** `{:ok, member}`, a `Members.Member` without their enrolments,
  or `{:error, :not_found}`; the bridge gives `Identity` only the member's
  public id and email.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Person
  participant A as API
  participant I as Identity
  participant B as Bridge
  participant M as Members
  participant DB as PostgreSQL

  C->>A: POST /api/v1/sign-in-links
  A->>I: request a sign-in link(email)
  I->>DB: select the user of the email
  alt no user
    I->>B: fetch_member_by_email(email)
    B->>M: fetch_member_by_email(email)
    M->>DB: select the member, by lower(email)
    M-->>B: the member, or not_found
    B-->>I: the member's public id and email
    I->>DB: register a user of no role, if a member
  end
  I-->>C: the sign-in link, by email, if a user
  A-->>C: 202, whether or not a member exists
```

**Main flow:**

1. The store reads the member whose email matches, without regard to case,
   without their enrolments.
2. The bridge gives `Identity` only the member's public id and email.

**Alternative flows and errors:**

- **No member:** `{:error, :not_found}`. The answer of the sign-in link and of
  the verification does not reveal it (D67).

**Postconditions:**

- Nothing changes in `Members`; `Identity` may link the user to the member.

**Tables and other contexts:**

- **Tables:** `members.members`.
- **Other contexts:** `Identity`, through the bridge; the partner's reference
  and name stay private to the partner.
