# Deployment

This document records the demo deployment of the API on Fly.io, tracked outside
the roadmap in issue #46. Since 2026-12-01 the API answers at
<https://loyalty-engine-api.fly.dev>, and since step 7.4 also at
<https://api.loyalty-engine.tolbier.com>, with fictitious data only.

## Plan

- The API runs on Fly.io and its PostgreSQL database on Neon, chosen over the
  Fly Managed Postgres Developer plan so the free allowance covers the API.
- The React client lives in its own repository, is served as an assets-only
  Cloudflare Worker at `https://loyalty-engine-web.ltoyos.workers.dev`, and
  reaches the API through CORS (D9). Since the web client's step 5.1 it also
  answers at `https://app.loyalty-engine.tolbier.com`; those two origins are
  the only ones allowed.
- Fly's Free plan gives a personal organization `$5` of usage a month once a
  card is added. Usage above it bills the whole month, so machines stop when
  idle and a spending alert is set. Check the
  [Fly.io pricing](https://docs.fly.io/about/pricing) before creating
  resources, because it changes.

[D22](DECISIONS.md#d22-deploy-the-demo-api-to-flyio-with-its-database-on-neon)
records the decision, and [the architecture](ARCHITECTURE.md#deployment) the
release, `fly.toml`, and the deploy job.

## Domain

The project uses `tolbier.com`, a domain the user already owned, so the web
client and the API share one site and the session can live in an `HttpOnly`
cookie (section 7 of the roadmap).

- Registrar: cdmon, registered on 2026-10-21 for one year, so it expires on
  2027-10-21. Automatic renewal is on; losing the domain would break the app,
  the API, and the sign-in emails.
- Hosts: `api.loyalty-engine.tolbier.com` serves the API on Fly.io since
  step 7.4, and `app.loyalty-engine.tolbier.com` the web client's Worker
  since its step 5.1, which calls the API at `api.`.
  `loyalty-engine-api.fly.dev` keeps answering.
- DNS: Cloudflare's free plan hosts the zone, with the nameservers
  `karl.ns.cloudflare.com` and `nicole.ns.cloudflare.com` set at cdmon on
  2026-12-04; cdmon stays the registrar and DNSSEC is off. The zone held no
  records when it moved, so no email or website was in use. A Worker can
  serve a custom domain only from an active Cloudflare zone, which this is.
- The API's record is a `CNAME` from `api.loyalty-engine` to the target that
  `fly certs add api.loyalty-engine.tolbier.com` gave,
  `ldxyqx3.loyalty-engine-api.fly.dev`, with Cloudflare's proxy off and an
  automatic TTL, so Fly.io serves the host and issues its Let's Encrypt
  certificate, renewed automatically. `fly certs show
  api.loyalty-engine.tolbier.com` reports its state.
- Keep that record DNS only, whatever Cloudflare's banner suggests about
  proxying. Proxied, browsers would get Cloudflare's free certificate, which
  covers only one level below `tolbier.com`, so this second-level host would
  fail TLS; Fly.io's edge already terminates TLS in front of the API; and an
  API answering `no-store` gains nothing from caching. DDoS protection and
  security rules belong to step 16.1, which may proxy a first-level host or
  buy Cloudflare's Advanced Certificate Manager instead.
- Cloudflare's free Universal certificate covers `tolbier.com` and
  `*.tolbier.com`, not a second-level name. A Worker's custom domain gets its
  own certificate instead: `app.loyalty-engine.tolbier.com` has one from
  Google Trust Services naming it, checked in the web client's step 5.1, so
  the second-level names work and the first-level fallback was not needed.

## Local tooling

These steps are done once per developer machine.

1. Install `flyctl` on Linux. It installs to `~/.fly/bin`:

   ```bash
   curl -L https://fly.io/install.sh | sh
   ```

2. Add it to the `PATH`, for example in `~/.bashrc`, and check it:

   ```bash
   export FLYCTL_INSTALL="$HOME/.fly"
   export PATH="$FLYCTL_INSTALL/bin:$PATH"
   fly version
   ```

3. Sign in. The command opens the browser:

   ```bash
   fly auth login
   ```

4. Optionally, register the Fly.io MCP server, which `flyctl` includes, so
   Claude Code can manage apps, machines, secrets, and logs. Restart the session
   afterwards:

   ```bash
   claude mcp add fly -- fly mcp server
   claude mcp list
   ```

   `fly mcp server` waits for a client on standard input, so it does not return
   when run by hand. The MCP server has no tools to create Managed Postgres
   clusters or to deploy; use `fly mpg` and `fly deploy` for those.

## Database on Neon

The demo database is a Neon project, chosen instead of Fly Managed Postgres so
the Fly allowance covers only the API. On 2026-12-01 the project
`late-waterfall-99410869` was created with a `production` branch, in the
organization `org-little-mud-37186186`.

Neon's onboarding proposes a setup for JavaScript applications: install the
`neon` CLI with npm, run `neon init` and `neon deploy` to generate `neon.ts` and
pull the connection variables into `.env.local`, and test with `npm run build`.
It does not fit this Elixir API and is not used:

- The API reads the database from `DATABASE_URL` in production (D9). There is no
  npm build, and no database driver to choose: Ecto with Postgrex connects.
- Pulling the credentials into a local env file would keep production secrets in
  the working tree.

Instead, copy the direct connection string of the `production` branch from the
Neon console, not the pooled one, and set it as the `DATABASE_URL` secret of the
Fly app from the Fly dashboard or with `fly secrets set` in a local terminal.
Since step 11.7 the import pipeline listens with `LISTEN` on a connection of
its own, which a pooler in transaction mode would not keep (D68).
Never commit it or paste it into a shared conversation. The connection to Neon
crosses the internet, so Ecto connects with TLS in production.

## First deployment

Run these steps once, from the repository root, with `flyctl` signed in. The
app is created without deploying, because it needs its secrets first. Fly
launches no machine, not even the one of the release command, until the
organization has billing information, and it no longer provisions resources in
the `mad` and `cdg` regions.

1. Create the app. Its region, `fra`, comes from `fly.toml`:

   ```bash
   fly apps create loyalty-engine-api --org personal
   ```

2. Set the secrets. Paste the Neon connection string only in your own terminal
   or in the Fly dashboard:

   ```bash
   fly secrets set --stage DATABASE_URL='postgresql://...'
   fly secrets set --stage SECRET_KEY_BASE="$(mix phx.gen.secret)"
   ```

   `--stage` stores them without starting a deployment.
   `CORS_ALLOWED_ORIGINS` is not a secret, since browsers see it in
   `access-control-allow-origin`: it is set in the `[env]` section of
   `fly.toml`, as exact origins with scheme and without a path, separated by
   commas. Do not also set it with `fly secrets`, because a secret would take
   precedence over `[env]`. Local and preview origins of the client are not
   allowed; develop the client against the local API instead.

3. Deploy. Fly builds the `Dockerfile` remotely, runs the migrations as the
   release command, and replaces the machine only when the health check passes:

   ```bash
   fly deploy --remote-only
   ```

4. Check the API:

   ```bash
   curl -i https://api.loyalty-engine.tolbier.com/api/health
   curl -i https://api.loyalty-engine.tolbier.com/api/v1/members
   ```

   The health check returns `200` when the database answers. Logs are shown by
   `fly logs`.

5. Set a spending alert in the Fly dashboard, under the organization's billing.

## Sign-in emails

Since step 7.5 the API emails sign-in links through Resend (D42, D44), from
`sign-in@mail.tolbier.com`, a sending subdomain that keeps the reputation of
`tolbier.com` apart. `fly.toml` sets `MAIL_FROM` and `SIGN_IN_URL`, the web
client's page that receives the link. The release does not start without
`RESEND_API_KEY`, so store it before the first deployment that needs it.

1. Create a free account at Resend and add the domain `mail.tolbier.com`,
   in the region closest to the API, Ireland (`eu-west-1`).
2. Add the records Resend lists, its DKIM `TXT`, and the `MX` and SPF `TXT`
   of its bounce subdomain, in Cloudflare's DNS for `tolbier.com`, all DNS
   only, and wait until Resend shows the domain as verified.
3. Create an API key with sending access to `mail.tolbier.com` only, and
   store it as a secret from your own terminal, so it is pasted nowhere
   else. `--stage` stores it without restarting the machine; the next
   deployment uses it:

   ```bash
   fly secrets set --stage RESEND_API_KEY='re_...'
   ```

4. After the deployment, create the first operator, who signs in with a link
   sent to that email:

   ```bash
   fly ssh console -C "/app/bin/loyalty_engine_api eval 'LoyaltyEngine.Release.create_user(\"you@example.com\", operator: true)'"
   ```

[The production setup](SETUP_PROD.md) gathers the commands that operate the
demo afterwards, such as creating users and fake members and resetting the
database.

Resend's free plan sends 3,000 emails a month and 100 a day, far above what
the rate limits of D44 let one address or email request.

## Webhook secrets

Since step 8.2 the API encrypts each partner's webhook secret with AES-256-GCM
(D62), under a key held in the `WEBHOOK_ENCRYPTION_KEY` secret: 32 random
bytes in Base64. The release does not start without it, so store it before
the first deployment that needs it, from your own terminal:

```bash
fly secrets set --stage WEBHOOK_ENCRYPTION_KEY="$(openssl rand -base64 32)"
```

Keep the key unchanged: the stored secrets can be read only with it. Losing
it means every partner sets its endpoint again, with a new secret. Oban's
jobs live in the same Neon database, in `oban_jobs`, and need no other
service.

## Tuning

Since step 11.9 the validities of links and sessions, and since step 11.4
those of personal tokens, the sign-in rate limits, the import limits and
pipeline, and the webhook queue read their values from the environment, with
the code's former values as defaults (D70).
[The configuration](CONFIGURATION.md) lists the variables. To change one, set
it in the `[env]` section of `fly.toml` and deploy, or with `fly secrets set`
to apply it with a restart. An invalid value stops the release, and the
machines keep the previous one.

`CLIENT_IP_HEADER` defaults to `fly-client-ip` in production, the header
Fly.io's proxy sets with the client's address. The proxy overwrites any
`Fly-Client-IP` a client sends, as step 11.18 checked (D47), so the sign-in
throttle and the API keys' address ranges see the real address. Another
proxy needs a header here that it overwrites in the same way, never one it
only appends to, such as `X-Forwarded-For`, and an empty value uses the
connection's peer. To check it again:

```bash
curl -s -H 'Fly-Client-IP: 192.0.2.66' https://debug.fly.dev/ | grep -i fly-client-ip
```

The answer shows the caller's own address, not `192.0.2.66`.

The sign-in throttle counts on each machine, in memory (D47): its limits, per
address and per email, hold per machine, and a restart resets them. The app
runs one machine, which stops when idle (`min_machines_running = 0`). Before
running more, such as with `fly scale count`, the throttle needs a shared
count, or each limit multiplies by the number of machines.

## Requests against the demo

The requests files of D39 run against the demo by choosing their `prod`
environment, which sets `baseUrl` to `https://api.loyalty-engine.tolbier.com`: in
VS Code, with httpYac's environment selector, and from a terminal, with
`npx httpyac send --env prod`. The first request after an idle period waits
for the machine to start, and the successful `POST` requests create members in
the demo database, so use fictitious data. That is why the requests do not run
against the demo after each deployment; CI runs them against a throwaway
server instead (D41). The files that sign in read the development mailbox,
so they do not run against the demo.

## Reconcile the ledger

Reconcile the deployed ledger (D34) whenever a manual change touched the
database, after an incident, or before trusting the balances for a demo. It
only reads. An operator signed in to the web client or with a personal token
runs it with `GET /api/v1/operator/reconciliation` (D55); without the API:

```sh
fly ssh console -C "/app/bin/loyalty_engine_api rpc 'IO.inspect(LoyaltyEngine.Ledger.reconcile())'"
```

`{:ok, []}` means the ledger reconciles. Otherwise each `Discrepancy` names the
transaction or member account by public id, with the expected and actual
values. A scheduled job replaces this manual run in step 15.2.

## Automatic deployments

The `deploy` job of `.github/workflows/quality.yml` runs `flyctl deploy` on
each push to `main` after the `quality` and `requests` jobs pass, one
deployment at a time.
It needs a deploy token scoped to the app, stored as the repository secret
`FLY_API_TOKEN`:

```bash
fly tokens create deploy --app loyalty-engine-api --expiry 8760h
```

Copy the token into GitHub, under the repository's Settings, Secrets and
variables, Actions, without pasting it anywhere else. Until the secret exists,
the `deploy` job fails while the `quality` check still passes.

## Internal API reference on GitHub Pages

`.github/workflows/api-reference.yml` publishes `pages/index.html`, a Scalar
page, with the exported `apps/loyalty_engine_api/openapi.json` beside it, to
<https://tolbier.github.io/loyalty-engine-api/> on each push to `main` that
changes either, and on demand (D63). It needs GitHub Pages enabled once, with
GitHub Actions as its source:

```bash
gh api -X POST repos/tolbier/loyalty-engine-api/pages -f build_type=workflow
```

The page only reads the document: it sends no request to the API, which
needs no CORS change for it.

## Account state

- On 2026-12-01 the account had only the personal organization and one
  suspended app from 2023, `vroom-livebook`, unrelated to this project. Deleting
  it, with `fly apps destroy vroom-livebook` or from the app settings in the
  dashboard, also deletes its volumes; check them first.
