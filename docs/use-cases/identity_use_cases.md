# Identity use cases

The use cases of the `Identity` context, from its facade: who calls each one
and through which endpoint or context, what it checks, changes, and answers.
Its A4 print is [`identity_use_cases.pdf`](identity_use_cases.pdf).
[The use cases by context](use_cases.md#how-to-read-it) say how to read it.

## The context

The `Identity` context owns the users, the tokens of their sign-in links,
invitations, sessions, personal tokens, demo links, and email verifications,
the users' links to members, and the partners' API keys (D42, D47, D67).
People sign in with magic links: a user asks for a link by email, and its
token becomes a session. Tools authenticate with personal tokens, and partner
systems with their partner's API keys. Only hashes of the secrets are stored.

Its facade is `LoyaltyEngine.Identity`. It depends only on `Audit`, to record
its changes; `Partners` calls it to register and invite users, and
`Bridges.MemberIdentities` implements its `Identity.Ports.MemberLookup` with
the members' facade, so it does not depend on `Members` (D67). Each function
that changes state on a user's request takes its actor, a
`LoyaltyEngine.Audit.Actor`, and records the change in the audit log in the
same transaction (D74).

Three stores implement its ports: `Identity.Adapters.Ecto.UserStore` the
users, `Identity.Adapters.Ecto.TokenStore` the tokens and the links to
members, and `Identity.Adapters.Ecto.ApiKeyStore` the API keys; and
`Identity.Adapters.Swoosh.SignInMailer` sends every email.
`LoyaltyEngineApi.Auth` authenticates every request that needs credentials:
a session cookie or a personal token gives a user, and an API key, where a
route admits one, its partner's systems.

```mermaid
flowchart LR
  Person[Person]
  User[Signed-in user]
  Staff[Partner's user, operator]
  Operator[Operator]
  System[Partner's system]
  Auth[API Auth]
  Partners[Partners]
  Console[Release, Mix task]

  subgraph Identity[Identity]
    IDN1([IDN-1 Register a user])
    IDN2([IDN-2 Invite a user])
    IDN3([IDN-3 Request a sign-in link])
    IDN4([IDN-4 Sign in and out])
    IDN5([IDN-5 Link a member])
    IDN6([IDN-6 Add an email])
    IDN7([IDN-7 Verify an email])
    IDN8([IDN-8 Authenticate a user])
    IDN9([IDN-9 Authenticate an API key])
    IDN10([IDN-10 Manage personal tokens])
    IDN11([IDN-11 Manage API keys])
    IDN12([IDN-12 List a partner's users])
    IDN13([IDN-13 Manage operators])
    IDN14([IDN-14 Manage demo links])
  end

  Partners --> IDN1 & IDN2
  Console --> IDN1 & IDN14
  Person --> IDN3 & IDN4 & IDN7
  User --> IDN4 & IDN6 & IDN10
  Staff --> IDN11 & IDN12
  Operator --> IDN13
  Auth --> IDN8 & IDN9
  System --> IDN9
  IDN4 & IDN7 --> IDN5
  IDN13 --> IDN2
```

| Use case | Actor | Entry points | Module |
| --- | --- | --- | --- |
| IDN-1 Register a user | Partners, a release | Onboarding, inviting a colleague, `mix loyalty_engine.create_user` | `RegisterUser` |
| IDN-2 Invite a user | Partners, IDN-13 | Onboarding, inviting a colleague or an operator | `InviteUser` |
| IDN-3 Request a sign-in link | Anyone | `POST /api/v1/sign-in-links` | `RequestSignInLink` |
| IDN-4 Sign in and out | Anyone, a user | `POST /api/v1/sessions`, `DELETE /api/v1/sessions/current` | `SignIn` |
| IDN-5 Link a member | IDN-4, IDN-7 | Signing in, verifying an email | `LinkMember` |
| IDN-6 Add an email | Member | `POST /api/v1/me/emails` | `AddEmail` |
| IDN-7 Verify an email | Anyone with the link | `POST /api/v1/email-verifications` | `VerifyEmail` |
| IDN-8 Authenticate a user | API Auth | Every request with a cookie or a personal token | `Authenticate` |
| IDN-9 Authenticate an API key | API Auth | Every partner request with an API key | `AuthenticateApiKey` |
| IDN-10 Manage personal tokens | User | `/api/v1/me/tokens` | `ManagePersonalTokens` |
| IDN-11 Manage API keys | Partner's user, operator | `/api/v1/api-keys` | `ManageApiKeys` |
| IDN-12 List a partner's users | Partner's user, operator | `GET /api/v1/users` | `ListPartnerUsers` |
| IDN-13 Manage operators | Operator | `/api/v1/operator/operators` | `ManageOperators` |
| IDN-14 Manage demo links | Release console | `Release.create_demo_link/1`, `Release.delete_demo_link/1` | `ManageDemoLinks` |

Each function of a use case module, which a facade function delegates to,
calls its ports through their adapters: one row per adapter function, which
implements the port's callback of the same name. A function is named within
`Identity.UseCases.*`, a port within `Identity.Ports.*`, and an adapter within
`Identity.Adapters.*` or `LoyaltyEngine`. A blank cell repeats the one above.

| Use case | Function | Port | Adapter |
| --- | --- | --- | --- |
| IDN-1 | `RegisterUser.call/1` | `UserRegistrar` | `Ecto.UserStore.register/1` |
| IDN-2 | `InviteUser.call/2` | `InvitationIssuer` | `Ecto.TokenStore.insert_invitation/2` |
| | | `SignInLinkSender` | `Swoosh.SignInMailer.deliver_invitation/3` |
| | `InviteUser.operator/1` | `SignInLinkSender` | `Swoosh.SignInMailer.deliver_operator_invitation/2` |
| IDN-3 | `RequestSignInLink.call/1` | `SignInLinkIssuer` | `Ecto.TokenStore.fetch_user_by_email/1` |
| | | `SignInLinkIssuer` | `Ecto.TokenStore.insert_link/2` |
| | | `MemberLookup` | `Bridges.MemberIdentities.fetch_member_by_email/1` |
| | | `UserRegistrar` | `Ecto.UserStore.register/1` |
| | | `SignInLinkSender` | `Swoosh.SignInMailer.deliver/2` |
| IDN-4 | `SignIn.call/1` | `SessionStarter` | `Ecto.TokenStore.redeem_link/2` |
| | | `SessionStarter` | `Ecto.TokenStore.redeem_invitation/2` |
| | | `SessionStarter` | `Ecto.TokenStore.insert_session/2` |
| | | `DemoLinkManager` | `Ecto.TokenStore.fetch_demo_user/1` |
| | `SignIn.sign_out/1` | `SessionStarter` | `Ecto.TokenStore.delete_session/1` |
| IDN-5 | `LinkMember.call/2` | `MemberLookup` | `Bridges.MemberIdentities.fetch_member_by_email/1` |
| | | `MemberLinker` | `Ecto.TokenStore.link_member/2` |
| IDN-6 | `AddEmail.call/2` | `EmailVerifier` | `Ecto.TokenStore.insert_email_verification/4` |
| | | `SignInLinkSender` | `Swoosh.SignInMailer.deliver_email_verification/2` |
| IDN-7 | `VerifyEmail.call/1` | `EmailVerifier` | `Ecto.TokenStore.redeem_email_verification/2` |
| IDN-8 | `Authenticate.call/2` | `TokenVerifier` | `Ecto.TokenStore.fetch_session_user/2` |
| | | `TokenVerifier` | `Ecto.TokenStore.fetch_personal_user/2` |
| IDN-9 | `AuthenticateApiKey.call/2` | `ApiKeyVerifier` | `Ecto.ApiKeyStore.fetch_active/1` |
| | | `ApiKeyVerifier` | `Ecto.ApiKeyStore.touch/2` |
| IDN-10 | `ManagePersonalTokens.create/3` | `PersonalTokenManager` | `Ecto.TokenStore.insert_personal/4` |
| | `ManagePersonalTokens.list/1` | `PersonalTokenManager` | `Ecto.TokenStore.list_personal/1` |
| | `ManagePersonalTokens.revoke/3` | `PersonalTokenManager` | `Ecto.TokenStore.delete_personal/2` |
| IDN-11 | `ManageApiKeys.create/4` | `ApiKeyManager` | `Ecto.ApiKeyStore.insert/1` |
| | `ManageApiKeys.list/2` | `ApiKeyManager` | `Ecto.ApiKeyStore.list/1` |
| | `ManageApiKeys.revoke/4` | `ApiKeyManager` | `Ecto.ApiKeyStore.revoke/4` |
| | `ManageApiKeys.set_allowed_ips/5` | `ApiKeyManager` | `Ecto.ApiKeyStore.update_allowed_ips/3` |
| | `ManageApiKeys.archive/4` | `ApiKeyManager` | `Ecto.ApiKeyStore.archive/3` |
| IDN-12 | `ListPartnerUsers.call/2` | `UserDirectory` | `Ecto.UserStore.list_users_by_partner/1` |
| IDN-13 | `ManageOperators.list/1` | `OperatorRoster` | `Ecto.UserStore.list_operators/0` |
| | `ManageOperators.invite/3` | `OperatorRoster` | `Ecto.UserStore.grant_operator/1` |
| | | `UserRegistrar` | `Ecto.UserStore.register/1` |
| | `ManageOperators.revoke/3` | `OperatorRoster` | `Ecto.UserStore.lock_operators/1` |
| | | `OperatorRoster` | `Ecto.UserStore.revoke_operator/1` |
| IDN-14 | `ManageDemoLinks.create/1` | `OperatorRoster` | `Ecto.UserStore.grant_operator/1` |
| | | `UserRegistrar` | `Ecto.UserStore.register/1` |
| | | `SignInLinkIssuer` | `Ecto.TokenStore.fetch_user_by_email/1` |
| | | `DemoLinkManager` | `Ecto.TokenStore.replace_demo_link/2` |
| | `ManageDemoLinks.delete/1` | `DemoLinkManager` | `Ecto.TokenStore.delete_demo_link/1` |

`ManageDemoLinks.delete/1` also finds the user by email, as `create/1` does.
`InviteUser.operator/1` stores its invitation as `call/2` does. The settings
of a use case are on its **Facade** item: the session's validity with IDN-4,
and the personal tokens' validity and maximum with IDN-10. Five functions of
the facade serve no use case:

- **Not a use case:** `Identity.roles/1`, `Identity.member_ids/1`, and
  `Identity.manages_partner?/2`, the rules of an `Identity.User` that the
  API's views and plugs read: its roles (D42), the members it is (D67), and
  whether it manages a partner's settings (D52).
- **Not a use case:** `Identity.api_key?/1`, whether a bearer token is an
  API key's secret, by its `le_live_` prefix, for `LoyaltyEngineApi.Auth`;
  and `Identity.max_allowed_ips/0`, the most address ranges of a key, 20, for
  the settings and the API's schema.
- **Note.** These read a struct or a constant and change nothing, so they
  stay on the facade, which keeps `Identity.User` and `Identity.ApiKey`
  rules in one place: the API would otherwise reach into the schemas.

## IDN-1. Register a user

A user is created by an operator's task or by `Partners`, never by signing
up (D42): an operator, a partner's user, or a user of no role.

- **Actor:** `Partners`, onboarding a partner's first user or inviting a
  colleague; an operator's task, `mix loyalty_engine.create_user` or
  `Release.create_user/2`, through `Release.register_user/2`.
- **Entry points:** `Partners.UseCases.OnboardPartner`,
  `Partners.UseCases.InviteUser`, and `Release.register_user/2`.
- **Facade:** `Identity.register_user/1`.
- **Module:** `Identity.UseCases.RegisterUser`.
- **Ports:** `UserRegistrar`, in `Ecto.UserStore.register/1`.
- **Trigger:** a partner is onboarded with a user, a colleague is invited,
  or an operator creates a user.
- **Input:** `email`, required, trimmed, of the form `local@domain.tld`;
  `operator`, `false` by default; and `partner_id`, the public id of the
  partner whose staff the user is, if any.
- **Output:** `{:ok, user}`, an `Identity.User` without links to members.
- **Preconditions:** none; the caller checks who may register.

```mermaid
sequenceDiagram
  participant P as Partners
  participant I as Identity
  participant DB as PostgreSQL

  P->>I: register_user(attrs)
  I->>I: validate the email
  I->>DB: insert the user
  I-->>P: the user
```

**Main flow:**

1. `Identity.User.registration_changeset/1` trims and validates the email.
2. The store inserts the user, whose email is unique without regard to case.

**Alternative flows and errors:**

- **Invalid email:** `{:invalid, %{email: code}}`, `required` or
  `invalid_format`.
- **Email taken:** `email_taken`, by the unique index on `lower(email)`.
- **No partner:** `partner_not_found`, by the foreign key to the partners.

**Postconditions:**

- The user exists with its role; it records nothing: the caller's audit
  entry, such as `user_invited`, names the user.

**Tables and other contexts:**

- **Tables:** `identity.users`.
- **Other contexts:** none; `Partners` calls it within its own transaction.

## IDN-2. Invite a user

A new user, of a partner or an operator, gets an email to sign in for the
first time (D51, D64).

- **Actor:** `Partners`, after onboarding or inviting a colleague; IDN-13,
  after inviting an operator.
- **Entry points:** `Partners.UseCases.OnboardPartner` and
  `Partners.UseCases.InviteUser`, after their commit;
  `Identity.UseCases.ManageOperators`, through `InviteUser.operator/1`.
- **Facade:** `Identity.invite_user/2`.
- **Module:** `Identity.UseCases.InviteUser`.
- **Ports:** `InvitationIssuer`, in `Ecto.TokenStore.insert_invitation/2`;
  `SignInLinkSender`, in `Swoosh.SignInMailer.deliver_invitation/3` and
  `Swoosh.SignInMailer.deliver_operator_invitation/2`.
- **Trigger:** a new user's registration commits.
- **Input:** the user and the partner's name, or the operator.
- **Output:** `:ok`, always.
- **Preconditions:** the user exists.

```mermaid
sequenceDiagram
  participant P as Partners
  participant I as Identity
  participant DB as PostgreSQL
  participant E as Mailer

  P->>I: invite_user(user, partner_name)
  I->>DB: insert the invitation token's hash
  I->>E: the invitation, with the link
  I-->>P: ok
```

**Main flow:**

1. It generates a token and stores its hash as an invitation of the user,
   valid once for the configured time, 7 days by default (D70).
2. It emails the link, the configured `sign_in_url` with the token in its
   fragment, naming the partner, or as an operator's invitation.

**Alternative flows and errors:**

- **A failed delivery** is only logged: the user can still ask for a
  sign-in link (IDN-3).

**Postconditions:**

- The user has one more invitation, which IDN-4 redeems once.

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`.
- **Other contexts:** the shared mailer.
- **Note.** It records nothing in the audit log: the invitation follows
  `user_invited` or `operator_invited`, recorded by its caller.

## IDN-3. Request a sign-in link

A person asks for a link to sign in, by email (D42). The answer is the same
whether the email belongs to someone or not.

- **Actor:** anyone, from the web client's sign-in page.
- **Entry points:** `POST /api/v1/sign-in-links`, in
  `LoyaltyEngineApi.Sessions.Controller`, limited by
  `LoyaltyEngineApi.Sessions.Throttle`.
- **Facade:** `Identity.request_sign_in_link/1`.
- **Module:** `Identity.UseCases.RequestSignInLink`.
- **Ports:** `SignInLinkIssuer`, in `Ecto.TokenStore.fetch_user_by_email/1`
  and `Ecto.TokenStore.insert_link/2`; `MemberLookup`, in
  `Bridges.MemberIdentities.fetch_member_by_email/1`; `UserRegistrar`, in
  `Ecto.UserStore.register/1`; `SignInLinkSender`, in
  `Swoosh.SignInMailer.deliver/2`.
- **Trigger:** a person enters their email to sign in.
- **Input:** `email`, required, trimmed.
- **Output:** `:ok`. The API answers `202` with a message that a link was
  sent if the email belongs to a user.
- **Preconditions:** the throttle allows the request: by default 5 an hour
  for an email and 20 for an address.

```mermaid
sequenceDiagram
  participant C as Person
  participant A as API
  participant I as Identity
  participant M as Members
  participant DB as PostgreSQL
  participant E as Mailer

  C->>A: POST /api/v1/sign-in-links
  A->>I: request_sign_in_link(email)
  I->>DB: select the user of the email
  opt no user
    I->>M: fetch_member_by_email(email)
    I->>DB: insert a user of no role
  end
  I->>DB: insert the link token's hash
  I->>E: the sign-in link
  A-->>C: 202
```

**Main flow:**

1. It finds the user of the email, without regard to case.
2. Without one, it finds the member of the email through the bridge and
   registers a user of no role for them, which their sign-in links to the
   member (D67).
3. It stores the hash of a new token, valid once for 15 minutes by default
   (D70), and emails the link, the configured `sign_in_url` with the token in
   its fragment, so it never reaches a server log or a `Referer` header.

**Alternative flows and errors:**

- **No email:** `{:invalid, %{email: :required}}`, `422` on `email`.
- **Unknown email:** `:ok`, `202`, and nothing is sent.
- **Too many requests:** `429` with `Retry-After`, from the throttle.
- **A failed delivery** is only logged; the answer stays `202`.
- **The same member at once:** a concurrent request registers the user
  first; the second reads it.

**Postconditions:**

- A known user or member has one more sign-in link; nothing is recorded in
  the audit log.

**Tables and other contexts:**

- **Tables:** `identity.users`, `identity.users_tokens`.
- **Other contexts:** `Members.fetch_member_by_email/1`, through
  `Bridges.MemberIdentities`, and the shared mailer.

## IDN-4. Sign in and out

A person exchanges the token of a link for a session, and a signed-in user
ends it (D42, D51, D65).

- **Actor:** anyone with the token of a sign-in link, an invitation, or a
  demo link; a signed-in user, to sign out.
- **Entry points:** `POST /api/v1/sessions` and
  `DELETE /api/v1/sessions/current`, in
  `LoyaltyEngineApi.Sessions.Controller`; `LoyaltyEngineApi.Auth` reads the
  session's validity for its cookie.
- **Facade:** `Identity.sign_in/1`, `Identity.sign_out/1`, and
  `Identity.session_validity_s/0`.
- **Module:** `Identity.UseCases.SignIn`.
- **Ports:** `SessionStarter`, in `Ecto.TokenStore.redeem_link/2`,
  `Ecto.TokenStore.redeem_invitation/2`,
  `Ecto.TokenStore.insert_session/2`, and
  `Ecto.TokenStore.delete_session/1`; `DemoLinkManager`, in
  `Ecto.TokenStore.fetch_demo_user/1`.
- **Trigger:** the web client opens a link with a token in its fragment.
- **Input:** `token`, the link's secret; or the session's token, to sign
  out.
- **Output:** `{:ok, %{user, session_token, via}}`, `via` `:link`,
  `:invitation`, or `:demo_link`. The API answers `201` with the `users`
  resource and its CSRF token, and sets the `HttpOnly` cookie `le_session`;
  signing out answers `204` and deletes the cookie.
- **Preconditions:** a demo link signs in only while `DEMO_LINKS_ENABLED` is
  on.

```mermaid
sequenceDiagram
  participant C as Person
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  C->>A: POST /api/v1/sessions
  A->>I: sign_in(token)
  I->>DB: begin
  I->>DB: delete the link or invitation, or read the demo link
  I->>I: link the member of the email (IDN-5)
  I->>DB: insert the session, set the last sign-in
  opt a demo link
    I->>DB: insert the audit entry
  end
  I->>DB: commit
  A-->>C: 201, the user and the cookie
```

**Main flow:**

1. In one transaction, it redeems the token's hash as a sign-in link, valid
   once for 15 minutes, then as an invitation, valid once for 7 days, with
   one `DELETE ... RETURNING` each, so two requests cannot both use it; or
   it finds the operator of a demo link, valid any number of times (D65).
2. It links the user to the member of their email, if any (IDN-5).
3. It stores the hash of a new session, valid 60 days by default (D70), and
   the user's last sign-in time.
4. A sign-in with a demo link records its operator's
   `signed_in_with_demo_link`, with their email, each time (D74).

**Alternative flows and errors:**

- **Invalid, expired, or used link:** `invalid_link`; `401`
  `invalid_sign_in_link`, and nothing changes.
- **Signing out** an unknown session changes nothing; `204`.

**Postconditions:**

- The link or invitation is gone; the session's secret exists only in the
  cookie. Other sign-ins record nothing.

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`, `identity.users`,
  `identity.user_members`, and `audit.entries` for a demo link.
- **Other contexts:** `Audit.record_with/4` and, through IDN-5, `Members`.

## IDN-5. Link a member

A user who proves they control an email becomes the member enrolled with it,
which gives them the member role (D67).

- **Actor:** IDN-4 and IDN-7, inside their transaction.
- **Entry points:** `Identity.UseCases.SignIn` and
  `Identity.UseCases.VerifyEmail`.
- **Facade:** none; it serves other use cases of the context.
- **Module:** `Identity.UseCases.LinkMember`.
- **Ports:** `MemberLookup`, in
  `Bridges.MemberIdentities.fetch_member_by_email/1`; `MemberLinker`, in
  `Ecto.TokenStore.link_member/2`.
- **Trigger:** a sign-in or an email verification.
- **Input:** the user, with their links, and the proved email.
- **Output:** the user with their links.
- **Preconditions:** the caller proved the email: the user's own, through a
  link sent to it, or a verified one.

```mermaid
sequenceDiagram
  participant I as Identity
  participant M as Members
  participant DB as PostgreSQL

  I->>M: fetch_member_by_email(email)
  M-->>I: the member, or none
  opt a member not yet linked
    I->>DB: insert the link, or nothing on conflict
  end
```

**Main flow:**

1. It finds the member of the email, without regard to case, through the
   bridge.
2. If the user is not yet linked to them, it stores the link.

**Alternative flows and errors:**

- **No member,** or a member already linked: the user as is.

**Postconditions:**

- The user is linked to the member, and a member may be linked to several
  users; members, wallets, and their history are not merged (D67).

**Tables and other contexts:**

- **Tables:** `identity.user_members`.
- **Other contexts:** `Members.fetch_member_by_email/1`, through
  `Bridges.MemberIdentities`.

## IDN-6. Add an email

A member adds another email they own, to see the member enrolled with it
(D67).

- **Actor:** a signed-in member.
- **Entry points:** `POST /api/v1/me/emails`, in
  `LoyaltyEngineApi.MemberEmails.Controller`, limited by the throttle of
  IDN-3.
- **Facade:** `Identity.add_email/2`.
- **Module:** `Identity.UseCases.AddEmail`.
- **Ports:** `EmailVerifier`, in
  `Ecto.TokenStore.insert_email_verification/4`; `SignInLinkSender`, in
  `Swoosh.SignInMailer.deliver_email_verification/2`.
- **Trigger:** a member adds an email in the web client.
- **Input:** the user and `email`, required, of the form `local@domain.tld`.
- **Output:** `:ok`. The API answers `202` with a message.
- **Preconditions:** the user has the member role.

```mermaid
sequenceDiagram
  participant U as Member
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL
  participant E as Mailer

  U->>A: POST /api/v1/me/emails
  A->>I: add_email(user, email)
  I->>I: validate the email
  I->>DB: delete expired verifications, insert the new one
  I->>E: the verification link
  A-->>U: 202
```

**Main flow:**

1. `Identity.User.email_changeset/1` trims and validates the email.
2. The store deletes the expired verifications, so their emails are not
   kept, and stores the hash of a new token with the email.
3. It emails the link, the configured `email_verification_url` with the
   token in its fragment.

**Alternative flows and errors:**

- **Invalid email:** `required` or `invalid_format`, `422` on `email`.
- **Too many requests:** `429`. A failed delivery is only logged.

**Postconditions:**

- A verification, valid once for the configured time, waits for IDN-7; the
  answer never says whether a member has the email.

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`, with the email.
- **Other contexts:** the shared mailer.

## IDN-7. Verify an email

The link of IDN-6 proves the email, and its user becomes the member enrolled
with it (D67).

- **Actor:** anyone with the link, usually the member who asked for it.
- **Entry points:** `POST /api/v1/email-verifications`, in
  `LoyaltyEngineApi.MemberEmails.Controller`, without credentials.
- **Facade:** `Identity.verify_email/1`.
- **Module:** `Identity.UseCases.VerifyEmail`.
- **Ports:** `EmailVerifier`, in
  `Ecto.TokenStore.redeem_email_verification/2`.
- **Trigger:** the web client opens the verification link.
- **Input:** `token`, the link's secret.
- **Output:** `{:ok, user}` with their links; the API answers `204`.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Person
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  C->>A: POST /api/v1/email-verifications
  A->>I: verify_email(token)
  I->>DB: begin, delete the verification, returning its user and email
  I->>I: link the member of the email (IDN-5)
  I->>DB: commit
  A-->>C: 204
```

**Main flow:**

1. In one transaction, the store deletes the verification of the token's
   hash, valid once for the configured time (D70), and returns its user and
   email.
2. It links the user to the member of that email, if any (IDN-5).

**Alternative flows and errors:**

- **Invalid, expired, or used link:** `invalid_link`; `401`
  `invalid_verification_link`.

**Postconditions:**

- The verification is gone, and the user may have one more member.

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`, `identity.user_members`.
- **Other contexts:** `Members`, through IDN-5.
- **Review.** Linking a member changes what the user sees, yet it is not
  recorded in the audit log: the user is the actor and no partner is
  involved, but a support question about a member's access has no trace.

## IDN-8. Authenticate a user

`LoyaltyEngineApi.Auth` finds the user of a session cookie or a personal
token, for every request that needs credentials (D42).

- **Actor:** the API's `LoyaltyEngineApi.Auth` plug.
- **Entry points:** every authenticated route, with the cookie `le_session`
  or `Authorization: Bearer` and a personal token.
- **Facade:** `Identity.authenticate/2`.
- **Module:** `Identity.UseCases.Authenticate`.
- **Ports:** `TokenVerifier`, in `Ecto.TokenStore.fetch_session_user/2` and
  `Ecto.TokenStore.fetch_personal_user/2`.
- **Trigger:** a request with a session or a personal token.
- **Input:** the kind, `:session` or `:personal`, and the token.
- **Output:** `{:ok, user}` with their links; `Auth` assigns the user and
  the actor, the user with their email.
- **Preconditions:** none.

```mermaid
sequenceDiagram
  participant C as Client
  participant A as API Auth
  participant I as Identity
  participant DB as PostgreSQL

  C->>A: a request with a cookie or a token
  A->>I: authenticate(kind, token)
  I->>DB: select the user of the token's hash
  I-->>A: the user
  A->>A: assign the user and the actor
```

**Main flow:**

1. It hashes the token and finds the user of a session issued within the
   configured time, 60 days by default (D70), or of a personal token not yet
   expired (step 11.4).
2. A request with the cookie that changes state must also send its CSRF
   token, which `Auth` checks.

**Alternative flows and errors:**

- **Unknown, expired, or revoked token:** `unauthenticated`; `401` with
  `WWW-Authenticate: Bearer`. A bad bearer token never falls back to the
  cookie.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`, `identity.users`,
  `identity.user_members`.
- **Other contexts:** none.

## IDN-9. Authenticate an API key

`LoyaltyEngineApi.Auth` finds the active key of a secret, for a partner's
systems (D47).

- **Actor:** the API's `LoyaltyEngineApi.Auth` plug, for a partner's system.
- **Entry points:** every route that admits API keys, with
  `Authorization: Bearer le_live_...`.
- **Facade:** `Identity.authenticate_api_key/2`.
- **Module:** `Identity.UseCases.AuthenticateApiKey`.
- **Ports:** `ApiKeyVerifier`, in `Ecto.ApiKeyStore.fetch_active/1` and
  `Ecto.ApiKeyStore.touch/2`.
- **Trigger:** a request with an API key.
- **Input:** the secret, `le_live_<id>_<secret>`, and the client's address,
  as `LoyaltyEngineApi.ClientAddress` gives it.
- **Output:** `{:ok, api_key}` with its last use; `Auth` assigns the key and
  the actor, the key with its name.
- **Preconditions:** the route admits keys; elsewhere `403`
  `api_key_not_allowed`.

```mermaid
sequenceDiagram
  participant S as Partner's system
  participant A as API Auth
  participant I as Identity
  participant DB as PostgreSQL

  S->>A: a request with an API key
  A->>I: authenticate_api_key(secret, address)
  I->>DB: select the active key of the lookup id
  I->>I: compare the hash, check the address
  I->>DB: set its last use
  I-->>A: the key
```

**Main flow:**

1. The lookup id in the secret finds the active key, and the hash of the
   whole secret must match the stored one, compared in constant time.
2. A key limited to address ranges must be used from one of them.
3. The store records the key's last use.

**Alternative flows and errors:**

- **Unknown, revoked, or archived key:** `unauthenticated`; `401`.
- **Another address:** `address_not_allowed`; `403`
  `api_key_address_not_allowed`, without recording a use.

**Postconditions:**

- The key's `last_used_at` is the request's time.

**Tables and other contexts:**

- **Tables:** `identity.api_keys`.
- **Other contexts:** none.

## IDN-10. Manage personal tokens

A user creates, lists, and revokes the named tokens of their tools (D42,
step 11.4).

- **Actor:** a signed-in user, by session or personal token.
- **Entry points:** `GET /api/v1/me/tokens`, `POST /api/v1/me/tokens`, and
  `DELETE /api/v1/me/tokens/:id`, in `LoyaltyEngineApi.Users.Controller`;
  `LoyaltyEngine.Settings` reads the validity and the maximum.
- **Facade:** `Identity.create_personal_token/3`,
  `Identity.list_personal_tokens/1`, `Identity.revoke_personal_token/3`,
  `Identity.personal_token_validity_s/0`, and
  `Identity.max_personal_token_days/0`.
- **Module:** `Identity.UseCases.ManagePersonalTokens`.
- **Ports:** `PersonalTokenManager`, in
  `Ecto.TokenStore.insert_personal/4`, `Ecto.TokenStore.list_personal/1`,
  and `Ecto.TokenStore.delete_personal/2`.
- **Trigger:** a user connects a tool, reviews or removes its tokens.
- **Input:** the user; `name`, required, at most 100 code points;
  `expiresInDays`, a whole number from 1 to the maximum, 30 by default; a
  token's public id; and the actor.
- **Output:** `{:ok, %{token, secret}}`, the secret, starting `le_pat_`,
  only now; the tokens, oldest first, expired ones included; or the revoked
  token. The API answers `201` with `Location`, `200`, or `204`.
- **Preconditions:** a user; an API key answers `403`.

```mermaid
sequenceDiagram
  participant U as User
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  U->>A: POST /api/v1/me/tokens
  A->>I: create_personal_token(user, attrs, actor)
  I->>DB: begin
  I->>I: validate the name and the days
  I->>DB: insert the token's hash
  I->>DB: insert the audit entry, commit
  A-->>U: 201, the token and its secret
```

**Main flow:**

1. Creating validates the name and the days, and stores the hash of a new
   secret, which expires after the days asked or the configured validity,
   24 hours by default.
2. Revoking deletes one of the user's own tokens, returning it as it was.
3. Each records the actor's `personal_token_created` or
   `personal_token_revoked`, for the user's partner, with the token's name,
   in the same transaction (D74).

**Alternative flows and errors:**

- **Invalid values:** `name` `required` or `too_long`, `expiresInDays`
  `out_of_range`; `422`.
- **Unknown token,** another user's, or an id that is not a UUID:
  `not_found`, `404`, and nothing is recorded.

**Postconditions:**

- A revoked token stops authenticating at once (IDN-8).

**Tables and other contexts:**

- **Tables:** `identity.users_tokens`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4`.

## IDN-11. Manage API keys

A partner's user, or an operator acting for the partner, creates, lists,
limits, revokes, and archives the partner's API keys (D47, D52).

- **Actor:** a user of the partner, or an operator for the partner named in
  `X-Partner-Id` (D72).
- **Entry points:** `GET /api/v1/api-keys`, `POST /api/v1/api-keys`,
  `PATCH /api/v1/api-keys/:id`, `DELETE /api/v1/api-keys/:id`, and
  `POST /api/v1/api-keys/:id/archival`, in
  `LoyaltyEngineApi.ApiKeys.Controller`.
- **Facade:** `Identity.create_api_key/4`, `Identity.list_api_keys/2`,
  `Identity.set_api_key_allowed_ips/5`, `Identity.revoke_api_key/4`, and
  `Identity.archive_api_key/4`.
- **Module:** `Identity.UseCases.ManageApiKeys`.
- **Ports:** `ApiKeyManager`, in `Ecto.ApiKeyStore.insert/1`,
  `Ecto.ApiKeyStore.list/1`, `Ecto.ApiKeyStore.update_allowed_ips/3`,
  `Ecto.ApiKeyStore.revoke/4`, and `Ecto.ApiKeyStore.archive/3`.
- **Trigger:** a partner connects a system, rotates or retires a key.
- **Input:** the user, the partner's public id, a key's public id; `name`,
  required, at most 100 code points; `allowedIps`, at most 20 addresses or
  CIDR ranges, empty for any address; and the actor.
- **Output:** `{:ok, %{api_key, secret}}`, the secret `le_live_<id>_<secret>`
  only now; the keys, revoked ones included, oldest first; or the changed
  key. The API answers `201` with `Location`, `200`, or `204` to archiving.
- **Preconditions:** a user who manages the partner; an API key answers
  `403` `api_key_not_allowed`.

```mermaid
sequenceDiagram
  participant U as Partner's user
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  U->>A: POST /api/v1/api-keys
  A->>I: create_api_key(user, partner_id, attrs, actor)
  I->>DB: begin
  I->>I: check the user, validate the name and ranges
  I->>DB: insert the key's hash and creator
  I->>DB: insert the audit entry, commit
  A-->>U: 201, the key and its secret
```

**Main flow:**

1. Each function checks that the user is an operator or a user of the
   partner.
2. Creating stores the hash of a new secret with its lookup id, its name,
   its ranges, and its creator; limiting replaces the ranges of an active
   key; revoking sets the time and the revoker, keeping a first revocation;
   archiving hides a revoked key from every list for good, while its
   transactions still name it.
3. Each change records the actor's `api_key_created`,
   `api_key_allowed_ips_set`, `api_key_revoked`, or `api_key_archived`, for
   the partner and the key, with its name and ranges (D74).

**Alternative flows and errors:**

- **Not allowed:** `not_allowed`; `403` `partner_user_required`.
- **Invalid values:** `422` on `name` or `allowedIps`, `required`,
  `too_long`, or `invalid_format`.
- **Unknown or archived key:** `not_found`, `404`.
- **Limiting a revoked key:** `revoked`, `409` `api_key_revoked`; archiving
  an active one: `active`, `409` `api_key_active`.
- **Rejected:** nothing changes or is recorded.

**Postconditions:**

- A revoked key stops authenticating at once (IDN-9).

**Tables and other contexts:**

- **Tables:** `identity.api_keys`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4`.

## IDN-12. List a partner's users

A partner's user, or an operator, sees the partner's staff (D59).

- **Actor:** a user of the partner, or an operator for it.
- **Entry points:** `GET /api/v1/users`, in
  `LoyaltyEngineApi.PartnerUsers.Controller`.
- **Facade:** `Identity.list_partner_users/2`.
- **Module:** `Identity.UseCases.ListPartnerUsers`.
- **Ports:** `UserDirectory`, in `Ecto.UserStore.list_users_by_partner/1`.
- **Trigger:** the partner's back office shows its users.
- **Input:** the viewer and the partner's public id.
- **Output:** `{:ok, users}`, oldest first; the API answers `200` with the
  `users` resources.
- **Preconditions:** the viewer manages the partner.

```mermaid
sequenceDiagram
  participant U as Partner's user
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  U->>A: GET /api/v1/users
  A->>I: list_partner_users(viewer, partner_id)
  I->>I: check the viewer
  I->>DB: select the partner's users
  A-->>U: 200, the users
```

**Main flow:**

1. It checks that the viewer is an operator or a user of the partner.
2. The store reads the partner's users, oldest first.

**Alternative flows and errors:**

- **Not allowed:** `not_allowed`; `403` `partner_user_required`.

**Postconditions:**

- Nothing changes.

**Tables and other contexts:**

- **Tables:** `identity.users`.
- **Other contexts:** none.

## IDN-13. Manage operators

An operator lists the operators, invites one, and revokes another (D64).

- **Actor:** an operator.
- **Entry points:** `GET /api/v1/operator/operators`,
  `POST /api/v1/operator/operators`, and
  `DELETE /api/v1/operator/operators/:id`, in
  `LoyaltyEngineApi.Operator.Operators.Controller`.
- **Facade:** `Identity.list_operators/1`, `Identity.invite_operator/3`, and
  `Identity.revoke_operator/3`.
- **Module:** `Identity.UseCases.ManageOperators`.
- **Ports:** `OperatorRoster`, in `Ecto.UserStore.list_operators/0`,
  `Ecto.UserStore.grant_operator/1`, `Ecto.UserStore.lock_operators/1`, and
  `Ecto.UserStore.revoke_operator/1`; `UserRegistrar`, in
  `Ecto.UserStore.register/1`.
- **Trigger:** an operator manages the platform's team.
- **Input:** the operator; `email`; another operator's public id; and the
  actor.
- **Output:** `{:ok, operators}`, oldest first, or `{:ok, user}`. The API
  answers `200`, `201`, or `204`.
- **Preconditions:** the user is an operator, still when the revocation
  runs.

```mermaid
sequenceDiagram
  participant O as Operator
  participant A as API
  participant I as Identity
  participant DB as PostgreSQL

  O->>A: DELETE /api/v1/operator/operators/:id
  A->>I: revoke_operator(revoker, id, actor)
  I->>DB: begin, lock both users
  I->>DB: take the role, delete every token
  I->>DB: insert the audit entry, commit
  A-->>O: 204
```

**Main flow:**

1. Inviting validates the email, makes a user of no role, such as a revoked
   operator, one again, or registers a new operator, and invites them after
   the outermost commit (IDN-2).
2. Revoking locks the revoker and the operator, takes the role away, and
   deletes every token of the user, so their sessions and personal tokens
   stop at once.
3. Each records the actor's `operator_invited` or `operator_revoked`, for
   no partner, with the user's id and email, each time (D74).

**Alternative flows and errors:**

- **Not an operator:** `not_allowed`; `403` `operator_required`.
- **Invalid email:** `422` on `email`; another user's email: `email_taken`,
  `422` with the code `taken`.
- **Oneself:** `self`, `409` `operator_self_revocation`; an unknown id:
  `404`.
- **Two operators revoking each other at once:** the locks leave one, so
  the platform always keeps an operator.

**Postconditions:**

- A revoked operator is a user of no role, without tokens.

**Tables and other contexts:**

- **Tables:** `identity.users`, `identity.users_tokens`, `audit.entries`.
- **Other contexts:** `Audit.record_with/4` and the shared mailer, through
  IDN-2.

## IDN-14. Manage demo links

From the release console, an operator makes or deletes a permanent link that
signs in as an operator, for demonstrations (D65).

- **Actor:** a person with access to the release console.
- **Entry points:** `Release.create_demo_link/1` and
  `Release.delete_demo_link/1`, run with `bin/loyalty_engine eval`.
- **Facade:** `Identity.create_demo_link/1` and
  `Identity.delete_demo_link/1`.
- **Module:** `Identity.UseCases.ManageDemoLinks`.
- **Ports:** `OperatorRoster`, in `Ecto.UserStore.grant_operator/1`;
  `UserRegistrar`, in `Ecto.UserStore.register/1`; `SignInLinkIssuer`, in
  `Ecto.TokenStore.fetch_user_by_email/1`; `DemoLinkManager`, in
  `Ecto.TokenStore.replace_demo_link/2` and
  `Ecto.TokenStore.delete_demo_link/1`.
- **Trigger:** a demonstration needs an operator's sign-in without email.
- **Input:** an email.
- **Output:** `{:ok, %{user, url}}`, the link's URL only now; or `:ok`.
- **Preconditions:** none; the link signs in only while
  `DEMO_LINKS_ENABLED` is on (IDN-4).

```mermaid
sequenceDiagram
  participant P as Console
  participant I as Identity
  participant DB as PostgreSQL

  P->>I: create_demo_link(email)
  I->>I: validate the email
  I->>DB: begin
  I->>DB: make the user of the email an operator, or register one
  I->>DB: replace the demo link's hash
  I->>DB: commit
  I-->>P: the operator and the link's URL
```

**Main flow:**

1. In one transaction, it gives the role to a user of no role, keeps an
   existing operator, or registers a new one.
2. It replaces the operator's demo link with the hash of a new token and
   returns the URL, the configured `sign_in_url` with the token in its
   fragment.
3. Deleting finds the user of the email and deletes their demo link.

**Alternative flows and errors:**

- **Invalid email:** `{:invalid, errors}`; a partner user's email:
  `email_taken`.
- **Deleting** without a user or a link: `not_found`.

**Postconditions:**

- The operator has at most one demo link; each sign-in with it is recorded
  (IDN-4).

**Tables and other contexts:**

- **Tables:** `identity.users`, `identity.users_tokens`.
- **Other contexts:** none.
- **Review.** Making or deleting a demo link is not recorded in the audit
  log, though the link signs in as an operator: a system actor of the
  console, as the release has, would trace it (D74).
