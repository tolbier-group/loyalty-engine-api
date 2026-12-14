# Partners use cases

The use cases of the `Partners` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`partners_use_cases.pdf`](partners_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Partners` context owns the partners: the companies whose programs live in
`Ledger` and whose staff in `Identity`, which refer to a partner by its public
id (D45). An operator onboards a partner with its first program and user
(D51), and a partner's users invite their colleagues (D59).

Its facade is `LoyaltyEngine.Partners`. It depends on `Ledger`, to create the
first program, on `Identity`, to register and invite users, and on `Audit`,
to record its changes; none calls it back. Onboarding and inviting take their
actor, a `LoyaltyEngine.Audit.Actor`, and record the change in the audit log
in the same transaction (D74). The store implements three ports:
`Partners.Ports.PartnerRegistrar`, `Partners.Ports.PartnerFetcher`, and
`Partners.Ports.PartnerCatalog`, all in
`Partners.Adapters.Ecto.PartnerStore`; and `Bridges.PartnerWebhooks`
implements `Partners.Ports.RegistrationNotifier` with the webhooks' facade
(D62), so `Partners` does not depend on `Webhooks`.

The operator's routes, under `/api/v1/operator`, need an operator; any other
user answers `403` `operator_required` (D49). Inviting a colleague acts for
the partner of the request's scope (D72).

```mermaid
flowchart LR
  Operator[Operator]
  Partner[Partner's user]
  Release[Release, Mix task]
  Readers[API views, Members, the seed]
  Scope[Partner scope]

  subgraph Partners[Partners]
    PAR1([PAR-1 Onboard a partner])
    PAR2([PAR-2 Register a partner])
    PAR3([PAR-3 Invite a colleague])
    PAR4([PAR-4 Fetch a partner])
    PAR5([PAR-5 List the partners])
  end

  Operator --> PAR1 & PAR3 & PAR4 & PAR5
  Release --> PAR1
  PAR1 --> PAR2
  Partner --> PAR3
  Scope --> PAR4
  Readers --> PAR4 & PAR5
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| PAR-1 Onboard a partner | Operator, a release | `POST /api/v1/operator/partners`, `mix loyalty_engine.create_partner` | `OnboardPartner` |
| PAR-2 Register a partner | PAR-1 | Onboarding | `RegisterPartner` |
| PAR-3 Invite a colleague | Partner's user, operator | `POST /api/v1/users` | `InviteUser` |
| PAR-4 Fetch a partner | Operator, partner scope, Members, the seed | `GET /api/v1/operator/partners/:id`, `X-Partner-Id`, enrolment | `FetchPartner` |
| PAR-5 List the partners | Operator, a member, the API's views | `GET /api/v1/operator/partners`, summary, members, audit, the member's wallets | `ListPartners` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Partners.UseCases.*`, a port within `Partners.Ports.*`, and an adapter within
`Partners.Adapters.*` or `LoyaltyEngine`. A blank cell repeats the one above.
Onboarding and inviting call no port of their own: they go through PAR-2 and
the facades of other contexts.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| PAR-2 | `RegisterPartner.call/1` | `PartnerRegistrar` | `Ecto.PartnerStore.register/1` |
| | | `RegistrationNotifier` | `Bridges.PartnerWebhooks.notify/1` |
| PAR-4 | `FetchPartner.call/1` | `PartnerFetcher` | `Ecto.PartnerStore.fetch/1` |
| PAR-5 | `ListPartners.call/1` | `PartnerCatalog` | `Ecto.PartnerStore.list/1` |
| | `ListPartners.by_ids/1` | `PartnerCatalog` | `Ecto.PartnerStore.list_by_ids/1` |
| | `ListPartners.count/0` | `PartnerCatalog` | `Ecto.PartnerStore.count/0` |

One function of the facade serves no use case:

- **Not a use case:** `Partners.demo_partner_id/0`, the public id of the demo
  partner, which the migration that adds partners creates with the demo
  program. It is an ordinary partner: no request acts for it unless it is the
  caller's partner or the one an operator names (D72).
- **Review.** Only the tests call `Partners.demo_partner_id/0`, and the
  migration repeats its value. A constant of the tests' support would keep
  the facade to what its clients need.

## PAR-1. Onboard a partner

An operator brings a company onto the platform: the partner, its first
program, and, optionally, its first user, all or none (D51).

- **Actor:** an operator; a release or the Mix task, as the system actor
  `release`, without the invitation.
- **Entry points:** `POST /api/v1/operator/partners`, in
  `LoyaltyEngineApi.Operator.Partners.Controller`;
  `Release.create_partner/2`, through `Release.register_partner/2`, and
  `mix loyalty_engine.create_partner`.
- **Facade:** `Partners.onboard/3`.
- **Module:** `Partners.UseCases.OnboardPartner`.
- **Ports:** none of its own; it registers through PAR-2.
- **Trigger:** a company joins the platform.
- **Input:** `name`; `currency`, the program's code of 2 to 10 capital
  letters or digits, unique on the platform; `programName`, the partner's
  name by default; `userEmail`, optional; the actor; and the option `invite`,
  `true` but for a release.
- **Output:** `{:ok, %{partner, program, user}}`, `user` `nil` without an
  email. The API answers `201` with the `partners` resource, its
  `memberCount`, its program in `included`, and its path in `Location`.
- **Preconditions:** none; a name, a currency, or an email already used is an
  error.

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant P as Partners
  participant L as Ledger
  participant I as Identity
  participant DB as PostgreSQL

  O->>A: POST /api/v1/operator/partners
  A->>P: onboard(attrs, actor)
  P->>DB: begin
  P->>P: register the partner, PAR-2
  P->>L: create_program(partner_id, program)
  P->>I: register_user(email, partner_id)
  P->>DB: insert the audit entry, commit
  P-->>I: invite_user(user, name), after the commit
  A-->>O: 201, the partner and its program
```

**Main flow:**

1. The API parses the `partners` document: `name`, `programName`,
   `currency`, and `userEmail`.
2. In one transaction, through `Audit.record_with/4`:
   1. it registers the partner from its name (PAR-2), which also gives it its
      webhook endpoint;
   2. it creates the first program through `Ledger.create_program/2`;
   3. with an email, it registers the partner's first user through
      `Identity.register_user/1`;
   4. it records the actor's `partner_onboarded`, for the new partner, with
      its name and its program's name and currency (D74).
3. After the outermost commit, unless `invite: false`, the user is emailed a
   sign-in link through `Identity.invite_user/2`.
4. The API answers `201` with the partner, its programs, and its count.

**Alternative flows and errors:**

- **Invalid values:** `{:error, {:invalid, errors}}`, named by the
  onboarding's fields, of the first part rejected, in the order partner,
  program, user: `required`, `too_long`, or `invalid_format`. The API answers
  `422`, on `name`, `programName`, `currency`, or `userEmail`.
- **Taken:** `name_taken`, `currency_taken`, or `email_taken`; `422` with the
  code `taken` on that attribute.
- **An id from the client:** `403` `client_generated_id`.
- **Rejected:** nothing is stored, recorded, or sent.

**Postconditions:**

- The partner, its program, its endpoint, and its user, if any, exist
  together, with one `partner_onboarded` entry.

**Example:**

```http
POST /api/v1/operator/partners
Content-Type: application/vnd.api+json

{"data": {"type": "partners", "attributes": {"name": "Coffee Club",
  "currency": "BEANS", "userEmail": "ada@coffee.example"}}}
```

**Tables and other contexts:**

- **Tables:** `partners.partners`, `ledger.programs`, `identity.users`,
  `webhooks.endpoints`, and `audit.entries`.
- **Other contexts:** `Ledger.create_program/2`, `Identity.register_user/1`
  and `Identity.invite_user/2`, `Webhooks.create_endpoint/1` through PAR-2,
  and `Audit.record_with/4`. The API reads the programs from `Ledger` and the
  count from `Members`.

## PAR-2. Register a partner

The partner itself is registered, alone, with its name; onboarding does it
first, and the tests use it to create partners.

- **Actor:** PAR-1; the test suite through the facade.
- **Entry points:** `Partners.UseCases.OnboardPartner`, which calls the
  module directly.
- **Facade:** `Partners.register/1`.
- **Module:** `Partners.UseCases.RegisterPartner`.
- **Ports:** `PartnerRegistrar`, in `Ecto.PartnerStore.register/1`;
  `RegistrationNotifier`, in `Bridges.PartnerWebhooks.notify/1`.
- **Trigger:** an onboarding, or a test that needs a partner.
- **Input:** `name`: a required string, trimmed, of at most 100 code points,
  unique without regard to case.
- **Output:** `{:ok, partner}`, a `Partners.Partner` with its public id, or an
  error.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Onboarding
  participant P as Partners
  participant W as Webhooks
  participant DB as PostgreSQL

  C->>P: register(attrs)
  P->>P: validate the name
  P->>DB: insert the partner, in the caller's transaction
  P->>W: create_endpoint(partner_id), through the bridge
  W->>DB: insert the endpoint at the demo receiver
  P-->>C: the partner
```

**Main flow:**

1. `Partners.Partner.create_changeset/1` trims and validates the name.
2. In one transaction, which joins the caller's, the store inserts the
   partner, and the registration notifier gives it its webhook endpoint at
   the demo receiver, with a new secret (D62).

**Alternative flows and errors:**

- **Invalid name:** `{:error, {:invalid, %{name: code}}}`, `required` or
  `too_long`.
- **Name taken:** another partner has the name, in any case: `name_taken`.
- **A failed endpoint** raises and rolls the registration back.

**Postconditions:**

- The partner exists with its endpoint; it records no audit entry of its
  own: onboarding records the whole change.

**Tables and other contexts:**

- **Tables:** `partners.partners`, `webhooks.endpoints`.
- **Other contexts:** `Webhooks.create_endpoint/1`, through the bridge.

- **Review.** Only the tests call `Partners.register/1`; it registers a
  partner without a program or an audit entry. Onboarding is the one way the
  application registers a partner.

## PAR-3. Invite a colleague

A user of a partner, or an operator acting for it, invites a colleague, who
becomes a user of the partner and gets an email to sign in (D59).

- **Actor:** a user of the partner, or an operator, who acts for any partner
  (D52).
- **Entry points:** `POST /api/v1/users`, in
  `LoyaltyEngineApi.PartnerUsers.Controller`, after `LoyaltyEngineApi.Auth`,
  which admits a session or a personal token, not an API key.
- **Facade:** `Partners.invite_user/4`.
- **Module:** `Partners.UseCases.InviteUser`.
- **Ports:** none; it registers and invites through `Identity`.
- **Trigger:** a partner adds a colleague to its back office.
- **Input:** the inviting user, the partner's public id from the scope, the
  `email`, and the actor.
- **Output:** `{:ok, user}`, an `Identity.User` of the partner. The API
  answers `201` with the invited `users` resource.
- **Preconditions:** the inviter is the partner's user or an operator.

```mermaid
sequenceDiagram
  participant U as Partner's user
  participant A as API
  participant P as Partners
  participant I as Identity
  participant DB as PostgreSQL

  U->>A: POST /api/v1/users
  A->>P: invite_user(inviter, partner_id, attrs, actor)
  P->>DB: begin
  P->>P: check the inviter, fetch the partner
  P->>I: register_user(email, partner_id)
  P->>DB: insert the audit entry, commit
  P-->>I: invite_user(user, partner name), after the commit
  A-->>U: 201, the invited user
```

**Main flow:**

1. In one transaction, through `Audit.record_with/4`:
   1. it checks that the inviter is an operator or a user of the partner;
   2. it fetches the partner (PAR-4), for its name;
   3. it registers the user of the partner through
      `Identity.register_user/1`;
   4. it records the actor's `user_invited`, for the partner and the user,
      with the email (D74).
2. After the outermost commit, `Identity.invite_user/2` emails the user a
   sign-in link naming the partner.

**Alternative flows and errors:**

- **Not allowed:** `not_allowed`; `403` `partner_user_required`.
- **No partner:** `partner_not_found`; `404`.
- **Invalid email:** `{:invalid, %{email: code}}`, `required` or
  `invalid_format`; `422` on `email`.
- **Email taken:** `email_taken`; `422` on `email` with the code `taken`.
- **Rejected:** nothing is stored, recorded, or sent.

**Postconditions:**

- The user exists for the partner, with one `user_invited` entry, and is
  emailed once the change commits.

**Tables and other contexts:**

- **Tables:** `partners.partners`, `identity.users`, `audit.entries`.
- **Other contexts:** `Identity.register_user/1`, `Identity.invite_user/2`,
  and `Audit.record_with/4`.

## PAR-4. Fetch a partner

A client reads one partner by its public id: the operator's view, the
partner an operator chooses to act for, or the partner of an enrolment.

- **Actor:** an operator; the API's partner scope; Members; the seed.
- **Entry points:**
  - `GET /api/v1/operator/partners/:id`, the partner with its programs and
    its number of members;
  - `LoyaltyEngineApi.PartnerScope`, which checks the partner an operator
    names in `X-Partner-Id` (D72);
  - `Members.UseCases.EnrolMember`, for the partner's name;
  - `Release.register_fake_members/2`, before seeding members;
  - `Partners.UseCases.InviteUser` (PAR-3).
- **Facade:** `Partners.fetch_partner/1`.
- **Module:** `Partners.UseCases.FetchPartner`.
- **Ports:** `PartnerFetcher`, in `Ecto.PartnerStore.fetch/1`.
- **Trigger:** an operator opens a partner or acts for one; a customer is
  enrolled or invited for a partner.
- **Input:** the partner's public id.
- **Output:** `{:ok, partner}`, a `Partners.Partner`, or
  `{:error, :not_found}`. The API answers `200` with the `partners`
  resource of PAR-1.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant P as Partners
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/partners/:id
  A->>P: fetch_partner(id)
  P->>P: cast the public id
  P->>DB: select the partner
  alt found
    P-->>A: the partner
    A-->>O: 200, the partner, its programs, and its count
  else unknown
    P-->>A: not_found
    A-->>O: 404
  end
```

**Main flow:**

1. The use case casts the public id; one that is not a UUID is not found
   without a lookup.
2. The store reads the partner.

**Alternative flows and errors:**

- **Unknown partner:** `{:error, :not_found}`: `404` `not_found`; through
  `X-Partner-Id`, `404` `partner_not_found`; in an enrolment,
  `partner_not_found`.

**Postconditions:**

- Nothing changes.

**Example:**

```json
{"data": {"type": "partners", "id": "5d2a…",
  "attributes": {"name": "Coffee Club", "memberCount": 42},
  "relationships": {"programs": {"data": [{"type": "programs", "id": "7e…"}]}}},
 "included": [{"type": "programs", "id": "7e…",
  "attributes": {"name": "Coffee Club", "currency": "BEANS"}}]}
```

**Tables and other contexts:**

- **Tables:** `partners.partners`.
- **Other contexts:** the API reads the programs from `Ledger` and the count
  from `Members`.

## PAR-5. List the partners

An operator pages through every partner; the API's views name the partners
of what they show; the operator's summary counts them.

- **Actor:** an operator; a member, for the names in their wallets.
- **Entry points:**
  - `GET /api/v1/operator/partners`, with `page[number]` and `page[size]`;
  - `GET /api/v1/operator/summary`, the number of partners and the names of
    the programs' partners (D53);
  - `GET /api/v1/operator/members` and `GET /api/v1/operator/audit-entries`,
    the partners' names;
  - `GET /api/v1/me/wallets` and `GET /api/v1/me/transactions`, the names of
    the partners of a member's programs (D67).
- **Facade:** `Partners.list_partners/1`, `Partners.list_partners_by_ids/1`,
  and `Partners.count_partners/0`.
- **Module:** `Partners.UseCases.ListPartners`.
- **Ports:** `PartnerCatalog`, in `Ecto.PartnerStore.list/1`,
  `Ecto.PartnerStore.list_by_ids/1`, and `Ecto.PartnerStore.count/0`.
- **Trigger:** an operator lists the partners or opens a dashboard; a view
  names partners.
- **Input:** the page, as for members (D18); a list of public ids; or
  nothing, to count.
- **Output:** a listing of `entries`, `total`, and `page`; a map from each
  public id to its partner; or the number of partners. The API answers `200`
  with the `partners` resources of PAR-1, their programs in `included`, the
  page links, and `meta.total`.
- **Preconditions:** listing every partner needs an operator (D49).

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant P as Partners
  participant DB as PostgreSQL

  O->>A: GET /api/v1/operator/partners
  A->>P: list_partners(page)
  P->>P: validate the page
  P->>DB: select a page of partners and count them
  P-->>A: the page and its total
  A-->>O: 200, the partners, their programs, and their counts
```

**Main flow:**

1. Listing, `Infrastructure.Page.new/1` validates the page, and the store
   reads a page of partners in the order of registration, and their total.
2. By ids, the use case keeps the ids that are UUIDs, once each, and the
   store reads those partners, keyed by public id.
3. Counting, the store counts the partners.

**Alternative flows and errors:**

- **Invalid page:** `invalid_page`; `400`.
- **Unknown ids,** and ids that are not UUIDs, are left out of the map.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `partners.partners`.
- **Other contexts:** the API reads the programs from `Ledger` and the counts
  from `Members`.
