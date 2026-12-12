# Local Setup

A short guide to run Loyalty Engine on your machine from scratch: the API in
this repository and the web client in `loyalty-engine-web`, and to reset the
database when you need a clean start. [The production setup](SETUP_PROD.md)
covers the same tasks for the deployed demo.

## What you need

- Docker with Compose, for PostgreSQL.
- Erlang/OTP 29.1.2 and Elixir 1.20.5, pinned in `.tool-versions` of the API.
- Node.js 24.21.0 and npm 11, pinned in `.node-version` of the web client.

With asdf, run `asdf install` in each repository. For Node.js, enable
`legacy_version_file = yes` in `~/.asdfrc` so asdf reads `.node-version`.

## Start the API

In `loyalty-engine-api`:

1. Allow the web client's origin through CORS. Copy `.envrc.example` to
   `.envrc`, set `CORS_ALLOWED_ORIGINS=http://localhost:5173` in it, and load
   it in each terminal:

   ```bash
   cp .envrc.example .envrc
   source .envrc
   ```

2. Start PostgreSQL and wait until it is healthy:

   ```bash
   docker compose up -d --wait
   ```

3. The first time only, fetch the dependencies and create and migrate the
   development database:

   ```bash
   mix setup
   ```

4. Start the server:

   ```bash
   mix phx.server
   ```

The API listens on <http://localhost:4000>. Check it with
`curl -i http://localhost:4000/api/health`, which returns `200` when the
database is reachable.

## Start the web client

In `loyalty-engine-web`, with the API running:

```bash
npm install
npm run dev
```

Open <http://localhost:5173>. It shows "API available" when it reaches the
API, and "API unreachable" when the API is stopped or CORS blocks the origin.
The API's URL comes from `.env.development`, so no setup is needed.

## Sign in

The database starts without users. Create one in the API, then sign in from
the web client:

```bash
mix loyalty_engine.create_user you@example.com --operator
```

1. Request a link at <http://localhost:5173/sign-in>.
2. Open the email in the local mailbox at <http://localhost:4000/dev/mailbox>.
3. Follow its link, which returns to the web client signed in.

Every API endpoint except the health check, the API reference, and sign-in
requires credentials (D48). An operator acts for the partner named by the
`X-Partner-Id` header (D60), and a user of no partner, such as a member, acts
for none (D72). To work as a partner user,
create a partner with its first program and a user of that partner, who asks
for a sign-in link:

```bash
mix loyalty_engine.create_partner Acme --currency ACME --program "Acme Points" --user you@acme.com
```

An operator can also onboard it with `POST /api/v1/operator/partners`, which
emails the user an invitation, in the local mailbox (D51). Add more users with
the id the task prints: `mix loyalty_engine.create_user colleague@acme.com
--partner PARTNER_ID`.

That user reaches only the partner's programs, such as `ACME`, and not `DEMO`.

## Fake members

The database starts without members. To fill it with fake customers of a
partner and their wallets, with references from `fake-001` and emails from
`member-001@example.com` upward, run it with the partner's public id, such as
the one `create_partner` prints:

```bash
mix loyalty_engine.seed_members --partner PARTNER_ID             # 100 members
mix loyalty_engine.seed_members --partner PARTNER_ID --count 250
```

Customers already enrolled are kept, so running it again creates only the
missing ones. The seed sends no enrolment notices, which a member created from
the web client gets in the local mailbox. Their emails are fake: they are
members, not users, and cannot sign in. Only that partner sees them.

## Reset the database

Pick the lightest option that solves your problem. Stop `mix phx.server`
first, because a database with open connections cannot be dropped.

| Goal | Command, in `loyalty-engine-api` | Deletes |
| --- | --- | --- |
| Empty the development data | `mix ecto.reset` | The development database |
| Empty the test data | `MIX_ENV=test mix ecto.reset` | The test database |
| Start PostgreSQL from zero | `docker compose down -v` | Every local database |

`mix ecto.reset` drops the development database, creates it again, runs every
migration, and runs the seeds, which add nothing yet. Users and members are
deleted too, so create them again as in [Sign in](#sign-in) and
[Fake members](#fake-members).

The test database rarely needs a reset: `mix test` creates and migrates it,
and each test rolls back its changes.

`docker compose down -v` removes the `postgres_data` volume. Use it when
PostgreSQL itself is broken or after changing `PGUSER` or `PGPASSWORD`, which
only apply to an empty volume. Then start again:

```bash
docker compose up -d --wait
mix setup
```

After any reset, the web client may still hold a session cookie for a user
that no longer exists. Sign in again.

## Stop everything

Stop `mix phx.server` and `npm run dev` with `Ctrl+C`, then stop PostgreSQL,
keeping its data:

```bash
docker compose stop
```

Next time, run `docker compose up -d --wait`, `mix phx.server`, and
`npm run dev`; `mix setup` and `npm install` are needed only after new
dependencies or migrations. To apply new migrations alone, run
`mix ecto.migrate`.
