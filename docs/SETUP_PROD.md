# Production Setup

A short guide to operate the deployed demo day to day: deploy, check, create
users and fake members, and reset the database. It mirrors
[the local setup](SETUP_LOCAL.md). [The deployment](DEPLOYMENT.md) records how
the demo was set up the first time and why.

## What runs where

| Part | Where | URL |
| --- | --- | --- |
| API | Fly.io app `loyalty-engine-api`, region `fra` | <https://api.loyalty-engine.tolbier.com> |
| Database | Neon project `late-waterfall-99410869`, branch `production` | Only through `DATABASE_URL` |
| Web client | Cloudflare Worker `loyalty-engine-web`, behind Cloudflare Access | <https://app.loyalty-engine.tolbier.com> |
| Emails | Resend, from `sign-in@mail.tolbier.com` | Real inboxes |

## What you need

- `flyctl`, signed in with `fly auth login`, for the API commands.
- Access to the Neon console, only to reset the database.

Run the `fly` commands from the root of `loyalty-engine-api`, where
`fly.toml` names the app.

## Deploy

Nothing is deployed by hand. Merging a pull request into `main` deploys:

- **API:** the `deploy` job of the API repository runs `flyctl deploy` after
  `quality` and `requests` pass. The release command runs the pending
  migrations before the new version starts, and Fly replaces the machine only
  when the health check passes.
- **Web client:** the `deploy` job of the web repository runs
  `npx wrangler deploy` after its checks pass.

Follow each run in the Actions tab of its repository.

## Check the API

```bash
curl -i https://api.loyalty-engine.tolbier.com/api/health
fly status
fly logs
```

The health check returns `200` when the database answers. The machine stops
when idle, so the first request afterwards takes a few seconds while it starts.

`fly ssh console` needs a started machine and does not start one: with the
machine stopped, it fails with `app loyalty-engine-api has no started VMs`.
Before the `fly ssh` commands below, wake it with a request, or start it, and
wait until `fly status` shows it `started`:

```bash
curl -s https://api.loyalty-engine.tolbier.com/api/health
fly machine start   # alternative: pick the machine when asked
```

The machine stops again after a few idle minutes, so wake it again before a
later command.

## Users

Nobody signs up. Create a user, who then signs in with a link sent to that
real email:

```bash
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_user(\"you@example.com\", operator: true)'"
```

Leave out `, operator: true` for a user without roles.

To add a partner, an operator onboards it with `POST
/api/v1/operator/partners`, which creates its first program and partner user
and emails them an invitation valid for 7 days (D51). From a console, create
it with its first program, whose currency code must be unused on the
platform, and its first user, who is not emailed and asks for a sign-in link;
add more users with the id it prints:

```bash
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_partner(\"Acme\", currency: \"ACME\", program: \"Acme Points\", user: \"you@acme.com\")'"
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_user(\"colleague@acme.com\", partner: \"PARTNER_ID\")'"
```

A command that fails prints its reason, such as a currency already in use.

A partner user reaches only their partner's programs, and requests without
credentials answer `401` (D48). Operators see every partner and member in
their own views (D49), and act on the partner routes for the partner named by
the `X-Partner-Id` header, which they must send (D60). Any other user, such
as a member, acts for no partner (D72).

## Demo links

A demo link signs in as an operator any number of times and never expires
(D65), to hand the demo to someone without emails. Whoever holds it is a full
operator, so give each person their own. Turn the links on, which restarts
the machine without a deployment, and make one for an email, which becomes an
operator if needed; it prints the URL once, and making another replaces it:

```bash
fly secrets set DEMO_LINKS_ENABLED=true
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_demo_link(\"visitor@example.com\")'"
```

Delete one link, or turn every link off at once:

```bash
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.delete_demo_link(\"visitor@example.com\")'"
fly secrets set DEMO_LINKS_ENABLED=false
```

Revoking the operator from the Operator section deletes their link too, and
the audit log records each sign-in as *Signed in with a demo link*.

## Fake members

The database starts without members. To fill a partner's list with fake
customers and their wallets, from `fake-001` and `member-001@example.com`
upward, without sending them enrolment notices, give the partner's public id:

```bash
fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.seed_members(\"PARTNER_ID\", 100)'"
```

Customers already enrolled are kept, so running it again creates only the
missing ones. Members created from the web client get a notice by email,
through Resend: use addresses you own. This is the same seed as `mix loyalty_engine.seed_members`
locally, which a release cannot run because it has no Mix. There is no command
to remove the fake members; resetting the database is the only way.

## Check the ledger

After any manual change to the database, reconcile the ledger with `GET
/api/v1/operator/reconciliation` as an operator, or from the release. It only
reads:

```bash
fly ssh console -C "/app/bin/loyalty_engine_api rpc 'IO.inspect(LoyaltyEngine.Ledger.reconcile())'"
```

`{:ok, []}` means the balances match the movements.

## Reset the database

> [!WARNING]
> This deletes every member, wallet, movement, and user of the demo, and
> cannot be undone.

1. In the Neon console, create a branch of `production` as a backup. Neon can
   also restore `production` to an earlier point in time, within the history
   its plan keeps.

2. Open the SQL editor of the `production` branch and empty the schema:

   ```sql
   DROP SCHEMA public CASCADE;
   CREATE SCHEMA public;
   ```

3. Create the tables again with the migrations, which each deployment also
   runs:

   ```bash
   fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.migrate()'"
   ```

4. Create your user again, as in [Users](#users), and the fake members if you
   want them, as in [Fake members](#fake-members).

5. Sign in again in the web client: its session belonged to a user that no
   longer exists.

To apply pending migrations alone, without deleting data, run only step 3.
Delete the backup branch when you no longer need it.

## Secrets and settings

Secrets are set from your own terminal, never committed or pasted elsewhere:

```bash
fly secrets list
fly secrets set DATABASE_URL='postgresql://...'
```

Without `--stage`, setting a secret restarts the machine with it. The secrets
are `DATABASE_URL`, `SECRET_KEY_BASE`, `RESEND_API_KEY`, and
`WEBHOOK_ENCRYPTION_KEY`, the key that encrypts the partners' webhook secrets
(D62). Generate it in your terminal and never change it afterwards: the
secrets already stored could no longer be read, and each partner would have
to set its endpoint again for a new one. `DEMO_LINKS_ENABLED`, not a secret
but set as one so it changes without a deployment, turns the operators' demo
links on with `true`; anything else, or leaving it unset, keeps them off
(D65).

```bash
fly secrets set --stage WEBHOOK_ENCRYPTION_KEY="$(openssl rand -base64 32)"
```

Public settings, such as the CORS origins and the sign-in URL, live in the
`[env]` section of `fly.toml` and change with a pull request.

## Restart

```bash
fly apps restart loyalty-engine-api
```

Restarting does not touch the data, which lives in Neon.
